package provider

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/coder/websocket"
)

// fakeT3 speaks the verified 0.1.17 wire protocol: HTTP mint + ticket, WS
// orchestration RPC (Request/Exit envelope). Links live in memory.
type fakeT3 struct {
	t            *testing.T
	links        []peerLink
	mints        int
	githubTokens map[string]string // host -> token, like the server's secret store
	projects     []project
	clones       int
	srv          *httptest.Server
}

func newFakeT3(t *testing.T) *fakeT3 {
	f := &fakeT3{t: t, githubTokens: map[string]string{}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/projects", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-token" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"projects": f.projects, "updatedAt": "2026-12-29T00:00:00Z"})
	})
	mux.HandleFunc("POST /api/projects/mutate", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-token" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var p struct {
			Type, CommandID, ProjectID, Title, WorkspaceRoot string
		}
		_ = json.NewDecoder(r.Body).Decode(&p)
		if p.CommandID == "" || p.ProjectID == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		switch p.Type {
		case "project.create":
			rec := project{ID: p.ProjectID, Title: p.Title, WorkspaceRoot: p.WorkspaceRoot,
				CreatedAt: "2026-12-29T00:00:00Z", UpdatedAt: "2026-12-29T00:00:00Z"}
			f.projects = append(f.projects, rec)
			_ = json.NewEncoder(w).Encode(rec)
		case "project.update", "project.delete":
			for i, rec := range f.projects {
				if rec.ID != p.ProjectID {
					continue
				}
				if p.Type == "project.delete" {
					// Unregister only: the fake has no filesystem, mirroring
					// the server keeping the workspace files.
					f.projects = append(f.projects[:i], f.projects[i+1:]...)
					_ = json.NewEncoder(w).Encode(rec)
				} else {
					f.projects[i].Title = p.Title
					_ = json.NewEncoder(w).Encode(f.projects[i])
				}
				return
			}
			w.WriteHeader(http.StatusNotFound)
		default:
			w.WriteHeader(http.StatusBadRequest)
		}
	})
	mux.HandleFunc("POST /api/auth/pairing-token", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-token" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var body struct{ Access, Purpose, Label string }
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Purpose != "peer-link" || body.Access == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		f.mints++
		_ = json.NewEncoder(w).Encode(map[string]string{
			"id": "mint-1", "credential": "code-1", "expiresAt": "2027-01-01T00:00:00Z",
		})
	})
	mux.HandleFunc("POST /api/auth/websocket-ticket", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-token" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]string{"ticket": "ticket-1"})
	})
	mux.HandleFunc("/ws", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("orchestrationProtocol") != "2" || r.URL.Query().Get("wsTicket") != "ticket-1" {
			w.WriteHeader(http.StatusUpgradeRequired)
			return
		}
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer conn.CloseNow()
		ctx := r.Context()
		for {
			_, data, err := conn.Read(ctx)
			if err != nil {
				return
			}
			var req struct {
				Tag     string          `json:"_tag"`
				ID      string          `json:"id"`
				Method  string          `json:"tag"`
				Payload json.RawMessage `json:"payload"`
				Headers []any           `json:"headers"`
			}
			if err := json.Unmarshal(data, &req); err != nil || req.Tag != "Request" || req.Headers == nil {
				return
			}
			value, fail := f.dispatch(req.Method, req.Payload)
			exit := map[string]any{"_tag": "Success", "value": value}
			if fail != "" {
				exit = map[string]any{"_tag": "Failure", "cause": []any{
					map[string]any{"_tag": "Fail", "error": map[string]string{"_tag": "PeerLinkError", "message": fail}},
				}}
			}
			frame, _ := json.Marshal(map[string]any{"_tag": "Exit", "requestId": req.ID, "exit": exit})
			if err := conn.Write(ctx, websocket.MessageText, frame); err != nil {
				return
			}
		}
	})
	f.srv = httptest.NewServer(mux)
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeT3) dispatch(method string, payload json.RawMessage) (any, string) {
	switch method {
	case "peerLinks.list":
		return map[string]any{"links": f.links}, ""
	case "peerLinks.link":
		var p struct{ URL, PairingCode, Access string }
		_ = json.Unmarshal(payload, &p)
		if p.PairingCode != "code-1" {
			return nil, "pairing_rejected"
		}
		l := peerLink{
			EnvironmentID: "env-1", Label: "fake", URLs: []string{p.URL}, Access: p.Access,
			LinkedAt: "2026-12-27T00:00:00Z", ExpiresAt: "2027-01-26T00:00:00Z", Status: "reachable",
		}
		f.links = append(f.links, l)
		return l, ""
	case "peerLinks.unlink":
		var p struct{ EnvironmentID string }
		_ = json.Unmarshal(payload, &p)
		for i, l := range f.links {
			if l.EnvironmentID == p.EnvironmentID {
				f.links = append(f.links[:i], f.links[i+1:]...)
				return map[string]bool{"removed": true, "endedThere": true}, ""
			}
		}
		return map[string]bool{"removed": false}, ""
	case "sourceControl.cloneRepository":
		var p struct{ Provider, Repository, RemoteURL, DestinationPath, Protocol string }
		_ = json.Unmarshal(payload, &p)
		if p.DestinationPath == "" || (p.Repository == "" && p.RemoteURL == "") {
			return nil, "bad clone request"
		}
		f.clones++
		if p.Repository != "" {
			parts := strings.SplitN(p.Repository, "/", 2)
			for i, rec := range f.projects {
				if rec.WorkspaceRoot == p.DestinationPath {
					f.projects[i].RepositoryIdentity = &struct {
						Provider string `json:"provider"`
						Owner    string `json:"owner"`
						Name     string `json:"name"`
					}{Provider: "github", Owner: parts[0], Name: parts[1]}
				}
			}
		}
		return map[string]any{"cwd": p.DestinationPath, "remoteUrl": p.RemoteURL}, ""
	case "server.updateSettings":
		var p struct {
			Patch struct {
				SourceControlHosts map[string]struct {
					Tokens map[string]string `json:"tokens"`
				} `json:"sourceControlHosts"`
			} `json:"patch"`
		}
		if err := json.Unmarshal(payload, &p); err != nil {
			return nil, "bad patch"
		}
		for host, tok := range p.Patch.SourceControlHosts["github"].Tokens {
			if tok == "" {
				delete(f.githubTokens, host) // empty literal clears the token
			} else {
				f.githubTokens[host] = tok
			}
		}
		return map[string]any{}, ""
	case "server.getSettings":
		// Secret fields read back redacted, never as the stored value.
		tokens := map[string]any{}
		for host := range f.githubTokens {
			tokens[host] = "••••••"
		}
		return map[string]any{"sourceControlHosts": map[string]any{
			"github": map[string]any{"tokens": tokens},
		}}, ""
	}
	return nil, "unknown method " + method
}

func TestClientFullCycle(t *testing.T) {
	f := newFakeT3(t)
	c := newClient(f.srv.URL, f.srv.URL, "test-token")
	ctx := context.Background()

	mint, err := c.mint(ctx, "read-only", "probe")
	if err != nil {
		t.Fatal(err)
	}
	if mint.Credential != "code-1" {
		t.Fatalf("credential = %q", mint.Credential)
	}
	linked, err := c.link(ctx, "http://peer:3773", mint.Credential, "read-only", "")
	if err != nil {
		t.Fatal(err)
	}
	if linked.EnvironmentID != "env-1" || linked.Access != "read-only" {
		t.Fatalf("linked = %+v", linked)
	}
	links, err := c.list(ctx)
	if err != nil || len(links) != 1 {
		t.Fatalf("list = %v, %v", links, err)
	}
	out, err := c.unlink(ctx, "env-1")
	if err != nil || !out.Removed || !out.EndedThere {
		t.Fatalf("unlink = %+v, %v", out, err)
	}
	links, _ = c.list(ctx)
	if len(links) != 0 {
		t.Fatalf("links after unlink = %v", links)
	}
}

func TestClientGithubTokenCycle(t *testing.T) {
	f := newFakeT3(t)
	c := newClient(f.srv.URL, f.srv.URL, "test-token")
	ctx := context.Background()

	if present, err := c.githubTokenPresent(ctx, "github.com"); err != nil || present {
		t.Fatalf("present before set = %v, %v", present, err)
	}
	if err := c.setGithubToken(ctx, "github.com", "ghp-secret"); err != nil {
		t.Fatal(err)
	}
	if f.githubTokens["github.com"] != "ghp-secret" {
		t.Fatalf("stored = %q", f.githubTokens["github.com"])
	}
	if present, err := c.githubTokenPresent(ctx, "github.com"); err != nil || !present {
		t.Fatalf("present after set = %v, %v", present, err)
	}
	// Rotation updates in place; other hosts stay untouched.
	if err := c.setGithubToken(ctx, "github.com", "ghp-rotated"); err != nil {
		t.Fatal(err)
	}
	if f.githubTokens["github.com"] != "ghp-rotated" {
		t.Fatalf("rotated = %q", f.githubTokens["github.com"])
	}
	if err := c.setGithubToken(ctx, "github.com", ""); err != nil {
		t.Fatal(err)
	}
	if present, err := c.githubTokenPresent(ctx, "github.com"); err != nil || present {
		t.Fatalf("present after clear = %v, %v", present, err)
	}
}

func TestClientProjectCycle(t *testing.T) {
	f := newFakeT3(t)
	c := newClient(f.srv.URL, f.srv.URL, "test-token")
	ctx := context.Background()

	created, err := c.mutateProject(ctx, map[string]any{
		"type": "project.create", "commandId": "cmd-1", "projectId": "proj-1",
		"title": "demo", "workspaceRoot": "/tmp/ws/demo", "createWorkspaceRootIfMissing": true,
	})
	if err != nil || created.ID != "proj-1" {
		t.Fatalf("create = %+v, %v", created, err)
	}
	if err := c.cloneRepository(ctx, "org-404/demo", "", "/tmp/ws/demo", "https"); err != nil {
		t.Fatal(err)
	}
	projects, err := c.projects(ctx)
	if err != nil || len(projects) != 1 || projects[0].repoName() != "org-404/demo" {
		t.Fatalf("projects after clone = %+v, %v", projects, err)
	}
	updated, err := c.mutateProject(ctx, map[string]any{
		"type": "project.update", "commandId": "cmd-2", "projectId": "proj-1", "title": "renamed",
	})
	if err != nil || updated.Title != "renamed" {
		t.Fatalf("update = %+v, %v", updated, err)
	}
	if _, err := c.mutateProject(ctx, map[string]any{
		"type": "project.delete", "commandId": "cmd-3", "projectId": "proj-1",
	}); err != nil {
		t.Fatal(err)
	}
	projects, _ = c.projects(ctx)
	if len(projects) != 0 || f.clones != 1 {
		t.Fatalf("after delete: projects = %+v, clones = %d", projects, f.clones)
	}
}

func TestClientAuthAndProtocolErrors(t *testing.T) {
	f := newFakeT3(t)
	ctx := context.Background()

	bad := newClient(f.srv.URL, f.srv.URL, "wrong")
	if _, err := bad.mint(ctx, "read-only", "x"); err == nil || !strings.Contains(err.Error(), "401") {
		t.Fatalf("mint with bad token: %v", err)
	}
	if _, err := bad.list(ctx); err == nil {
		t.Fatal("list with bad token must fail")
	}
	if _, err := bad.projects(ctx); err == nil || !strings.Contains(err.Error(), "401") {
		t.Fatalf("projects with bad token: %v", err)
	}

	c := newClient(f.srv.URL, f.srv.URL, "test-token")
	if _, err := c.link(ctx, "http://peer:3773", "bad-code", "read-only", ""); err == nil || !strings.Contains(err.Error(), "pairing_rejected") {
		t.Fatalf("link with bad code: %v", err)
	}
}
