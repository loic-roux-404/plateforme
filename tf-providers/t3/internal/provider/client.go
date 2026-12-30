package provider

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/coder/websocket"
)

// client talks to one T3 Code server: HTTP for pairing-token mint, WebSocket
// orchestration RPC (protocol 2) for link CRUD. Wire format verified against
// t3 0.1.17: request {_tag:"Request",id,tag,payload,headers:[]}, reply
// {_tag:"Exit",requestId,exit:{_tag:"Success",value}|{_tag:"Failure",cause}}.
type client struct {
	baseURL string // API endpoint Terraform talks to, no trailing slash
	peerURL string // address peers use: what a link to this server points at
	token   string // bearer session, scopes access:read + access:write + orchestration:read
	http    *http.Client
}

func newClient(baseURL, peerURL, token string) *client {
	return &client{
		baseURL: strings.TrimRight(baseURL, "/"),
		peerURL: strings.TrimRight(peerURL, "/"),
		token:   token,
		http:    &http.Client{Timeout: 30 * time.Second},
	}
}

type mintResult struct {
	ID         string `json:"id"`
	Credential string `json:"credential"`
	ExpiresAt  string `json:"expiresAt"`
}

// mint creates a one-time peer-link pairing code on THIS server (the target).
// Equivalent of `t3 auth pairing create` on the target, scope access:write + orchestration:read.
func (c *client) mint(ctx context.Context, access, label string) (mintResult, error) {
	body, _ := json.Marshal(map[string]string{
		"access": access, "purpose": "peer-link", "label": label,
	})
	req, err := http.NewRequestWithContext(ctx, "POST", c.baseURL+"/api/auth/pairing-token", bytes.NewReader(body))
	if err != nil {
		return mintResult{}, err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return mintResult{}, err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		return mintResult{}, fmt.Errorf("mint: HTTP %d: %s", resp.StatusCode, truncate(string(raw), 300))
	}
	var out mintResult
	if err := json.Unmarshal(raw, &out); err != nil {
		return mintResult{}, fmt.Errorf("mint: decode: %w", err)
	}
	if out.Credential == "" {
		return mintResult{}, fmt.Errorf("mint: empty credential")
	}
	return out, nil
}

// peerLink mirrors the server's link record (peerLinks.list / peerLinks.link).
type peerLink struct {
	EnvironmentID string   `json:"environmentId"`
	Label         string   `json:"label"`
	URLs          []string `json:"urls"`
	Access        string   `json:"access"`
	LinkedAt      string   `json:"linkedAt"`
	ExpiresAt     string   `json:"expiresAt"`
	LastReachedAt *string  `json:"lastReachedAt"`
	LastError     *string  `json:"lastError"`
	Status        string   `json:"status"` // list only: reachable|unreachable|expired
}

func (c *client) list(ctx context.Context) ([]peerLink, error) {
	var out struct {
		Links []peerLink `json:"links"`
	}
	if err := c.rpc(ctx, "peerLinks.list", map[string]any{}, &out); err != nil {
		return nil, err
	}
	return out.Links, nil
}

func (c *client) link(ctx context.Context, targetURL, code, access, expectedLabel string) (peerLink, error) {
	payload := map[string]any{"url": targetURL, "pairingCode": code, "access": access}
	if expectedLabel != "" {
		payload["expectedLabel"] = expectedLabel
	}
	var out peerLink
	if err := c.rpc(ctx, "peerLinks.link", payload, &out); err != nil {
		return peerLink{}, err
	}
	return out, nil
}

type unlinkResult struct {
	Removed    bool `json:"removed"`
	EndedThere bool `json:"endedThere"`
}

func (c *client) unlink(ctx context.Context, environmentID string) (unlinkResult, error) {
	var out unlinkResult
	err := c.rpc(ctx, "peerLinks.unlink", map[string]any{"environmentId": environmentID}, &out)
	return out, err
}

// setGithubToken writes the GitHub source-control token through the settings
// API (server.updateSettings). The server moves the literal into its secret
// store and redacts it on read; an empty token clears it. The patch touches
// sourceControlHosts only, so the session needs settings:write (not
// providers:manage, which a secret-reference patch would require).
func (c *client) setGithubToken(ctx context.Context, host, token string) error {
	patch := map[string]any{"sourceControlHosts": map[string]any{
		"github": map[string]any{"tokens": map[string]any{host: token}},
	}}
	return c.rpc(ctx, "server.updateSettings", map[string]any{"patch": patch}, nil)
}

// githubTokenPresent reports whether the server holds a token for host.
// Reads are redacted (secret reference or mask), so the value itself cannot
// be compared — only presence.
func (c *client) githubTokenPresent(ctx context.Context, host string) (bool, error) {
	var out struct {
		SourceControlHosts map[string]struct {
			Tokens map[string]json.RawMessage `json:"tokens"`
		} `json:"sourceControlHosts"`
	}
	if err := c.rpc(ctx, "server.getSettings", map[string]any{}, &out); err != nil {
		return false, err
	}
	v, ok := out.SourceControlHosts["github"].Tokens[host]
	return ok && string(v) != `""` && string(v) != "null", nil
}

// project mirrors the server's project record (GET /api/projects,
// POST /api/projects/mutate). repositoryIdentity is nil until the workspace
// holds a git checkout the server has scanned.
type project struct {
	ID                 string `json:"id"`
	Title              string `json:"title"`
	WorkspaceRoot      string `json:"workspaceRoot"`
	RepositoryIdentity *struct {
		Provider string `json:"provider"`
		Owner    string `json:"owner"`
		Name     string `json:"name"`
	} `json:"repositoryIdentity"`
	CreatedAt string `json:"createdAt"`
	UpdatedAt string `json:"updatedAt"`
}

func (p project) repoName() string {
	if p.RepositoryIdentity == nil {
		return ""
	}
	return p.RepositoryIdentity.Owner + "/" + p.RepositoryIdentity.Name
}

// api runs one JSON request against the server's HTTP API (Bearer session).
func (c *client) api(ctx context.Context, method, path string, body any, out any) error {
	var rdr io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return err
		}
		rdr = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path, rdr)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("%s %s: HTTP %d: %s", method, path, resp.StatusCode, truncate(string(raw), 300))
	}
	if out != nil {
		if err := json.Unmarshal(raw, out); err != nil {
			return fmt.Errorf("%s %s: decode: %w", method, path, err)
		}
	}
	return nil
}

// projects lists the server's projects (scope orchestration:read).
func (c *client) projects(ctx context.Context) ([]project, error) {
	var out struct {
		Projects []project `json:"projects"`
	}
	if err := c.api(ctx, "GET", "/api/projects", nil, &out); err != nil {
		return nil, err
	}
	return out.Projects, nil
}

// mutateProject runs one project.create / project.update / project.delete
// command (scope orchestration:operate). project.delete unregisters only —
// the workspace files stay on disk (verified against t3 0.1.17).
func (c *client) mutateProject(ctx context.Context, payload map[string]any) (project, error) {
	var out project
	err := c.api(ctx, "POST", "/api/projects/mutate", payload, &out)
	return out, err
}

// cloneRepository clones a git repository into destinationPath through the
// server's own source-control integration (scope source-control:write). The
// RPC completes only when the clone finishes, so it gets a long timeout.
// repository ("owner/name") resolves through the server's GitHub token;
// remoteURL is a plain git URL alternative (no token needed for public or
// local repositories). destinationPath must exist and be empty, or already
// hold the same repository.
func (c *client) cloneRepository(ctx context.Context, repository, remoteURL, destinationPath, protocol string) error {
	payload := map[string]any{"destinationPath": destinationPath, "protocol": protocol}
	if repository != "" {
		payload["provider"] = "github"
		payload["repository"] = repository
	}
	if remoteURL != "" {
		payload["remoteUrl"] = remoteURL
	}
	return c.rpcTimeout(ctx, "sourceControl.cloneRepository", payload, nil, 10*time.Minute)
}

// rpc runs one orchestration call over a fresh WebSocket: issue a ticket over
// HTTP (Bearer), upgrade with ?orchestrationProtocol=2&wsTicket=…, send one
// Request, await its Exit. One connection per call keeps applies stateless.
func (c *client) rpc(ctx context.Context, tag string, payload any, out any) error {
	return c.rpcTimeout(ctx, tag, payload, out, 30*time.Second)
}

func (c *client) rpcTimeout(ctx context.Context, tag string, payload any, out any, timeout time.Duration) error {
	req, err := http.NewRequestWithContext(ctx, "POST", c.baseURL+"/api/auth/websocket-ticket", nil)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	resp, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("ws ticket: %w", err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("ws ticket: HTTP %d: %s", resp.StatusCode, truncate(string(raw), 300))
	}
	var ticket struct {
		Ticket string `json:"ticket"`
	}
	if err := json.Unmarshal(raw, &ticket); err != nil || ticket.Ticket == "" {
		return fmt.Errorf("ws ticket: bad response")
	}

	wsURL, err := url.Parse(c.baseURL)
	if err != nil {
		return err
	}
	switch wsURL.Scheme {
	case "https":
		wsURL.Scheme = "wss"
	default:
		wsURL.Scheme = "ws"
	}
	wsURL.Path = strings.TrimRight(wsURL.Path, "/") + "/ws"
	q := wsURL.Query()
	q.Set("orchestrationProtocol", "2")
	q.Set("wsTicket", ticket.Ticket)
	wsURL.RawQuery = q.Encode()

	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	conn, _, err := websocket.Dial(ctx, wsURL.String(), nil)
	if err != nil {
		return fmt.Errorf("ws dial: %w", err)
	}
	defer conn.CloseNow()

	frame, _ := json.Marshal(map[string]any{
		"_tag": "Request", "id": "1", "tag": tag, "payload": payload, "headers": []any{},
	})
	if err := conn.Write(ctx, websocket.MessageText, frame); err != nil {
		return fmt.Errorf("ws write %s: %w", tag, err)
	}
	_, data, err := conn.Read(ctx)
	if err != nil {
		return fmt.Errorf("ws read %s: %w", tag, err)
	}
	var exit struct {
		Tag       string `json:"_tag"`
		RequestID string `json:"requestId"`
		Exit      struct {
			Tag   string          `json:"_tag"`
			Value json.RawMessage `json:"value"`
			Cause []struct {
				Tag    string          `json:"_tag"`
				Error  json.RawMessage `json:"error"`
				Defect string          `json:"defect"`
			} `json:"cause"`
		} `json:"exit"`
	}
	if err := json.Unmarshal(data, &exit); err != nil {
		return fmt.Errorf("ws decode %s: %w", tag, err)
	}
	if exit.Tag != "Exit" || exit.RequestID != "1" {
		return fmt.Errorf("ws %s: unexpected frame %s", tag, truncate(string(data), 300))
	}
	if exit.Exit.Tag != "Success" {
		msg := "unknown failure"
		if len(exit.Exit.Cause) > 0 {
			c0 := exit.Exit.Cause[0]
			if c0.Tag == "Die" {
				msg = c0.Defect
			} else {
				var e struct {
					Tag     string `json:"_tag"`
					Message string `json:"message"`
				}
				_ = json.Unmarshal(c0.Error, &e)
				msg = e.Tag + ": " + e.Message
			}
		}
		return fmt.Errorf("%s: %s", tag, msg)
	}
	if out != nil {
		if err := json.Unmarshal(exit.Exit.Value, out); err != nil {
			return fmt.Errorf("ws decode %s value: %w", tag, err)
		}
	}
	return nil
}

func truncate(s string, n int) string {
	if len(s) <= n {
		return s
	}
	return s[:n] + "…"
}
