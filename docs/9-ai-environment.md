# AI environment: T3 Code + Claude Code

The AI environment runs **T3 Code as a headless server**, with **Claude Code as
its only agent provider**. The T3 web UI works in desktop and phone browsers;
the `t3` CLI manages projects, threads and linked environments. No Electron
desktop application is installed on either macOS or the Contabo worker.

Nix owns the packages, services and declarative settings. The commands below
match the pinned T3 Code CLI; check `t3 <command> --help` after a version
change because the pairing protocol and CLI can change together.

## Architecture

```mermaid
flowchart LR
  subgraph mac["macOS control host"]
    t3mac["T3 serve<br/>0.0.0.0:3773"]
    pairmac["pairing page<br/>0.0.0.0:3774"]
    claude["Claude Code"]
    rtk["rtk-proxy<br/>127.0.0.1:8080"]
    local["LiteLLM<br/>127.0.0.1:4000"]
    t3mac --> claude
    claude --> rtk --> local
  end

  subgraph node["Contabo NixOS worker"]
    t3node["T3 serve<br/>flannel.1:3773"]
    pairnode["pairing page<br/>flannel.1:3774"]
    nodeclaude["Claude Code"]
    t3node --> nodeclaude
  end

  browser["Mac browser or CLI<br/>(loopback)"] --> t3mac
  phone["Phone or remote browser"] --> proxy["NetBird reverse proxy"]
  proxy -->|"t3.mesh (All)"| t3node
  proxy -->|"mac.mesh (ops)"| t3mac
  proxy -->|"/pairing/"| pairmac
  proxy -->|"/pairing/"| pairnode
  nodeclaude --> mesh["LiteLLM<br/>litellm.mesh.domain"]
  local --> providers["OpenCode Zen<br/>Z.ai<br/>Alibaba"]
  mesh --> providers
```

| Component | macOS | Contabo worker |
|---|---|---|
| T3 listener | `0.0.0.0:3773` (loopback for the local CLI, mesh IP for peers); pairing page `:3774` | The node's `flannel.1` address, ports `3773` / `3774` |
| Service owner | home-manager LaunchAgents `org.nix-community.home.t3code`, `org.nix-community.home.t3code-pairing` | `systemd --user` services `t3code`, `t3-pairing-ui`, with lingering enabled for `admin` |
| Remote entry point | `https://mac.mesh.<paas_base_domain>` (ops-only peer target); locally `http://127.0.0.1:3773` — `mac.mesh` from the Mac itself answers 421 Loop Detected | `https://t3.mesh.<paas_base_domain>` through the NetBird reverse proxy |
| Model path | Claude Code → rtk-proxy → local LiteLLM | Claude Code → mesh LiteLLM with its master key |
| Settings | `nixos-darwin/t3code.nix` and `nixos-darwin/claude-code.nix` | `nixos/t3code.nix` |
| Shared agent configuration | `nixpkgs/claude-code-settings.nix` | Same file, without the macOS rtk hook or local endpoint |

The node's T3 port is not bound to its public or NetBird interface. The reverse
proxy supplies both HTTPS and the NetBird group gate. The agent itself runs as
`admin`, which has passwordless sudo on the node: **a remote T3 session is
root-equivalent on production**.

## Quick start

Every **browser** pairs once per environment, including a browser on the
server's own machine. Only the `t3` CLI on that machine skips pairing: it
self-issues a short-lived session and revokes it on exit.

| Browser runs on | Environment | Pairing page | UI after pairing |
|---|---|---|---|
| The Mac itself | Mac | `http://127.0.0.1:3774/` | `http://127.0.0.1:3773` |
| Another desktop, mesh peer in the ops group | Mac | `https://mac.mesh.<paas_base_domain>/pairing/` | `https://mac.mesh.<paas_base_domain>` |
| A phone, NetBird app, peer in the ops group | Mac | same as the row above | same as the row above |
| Any mesh peer in the ops group | Contabo worker | `https://t3.mesh.<paas_base_domain>/pairing/` | `https://t3.mesh.<paas_base_domain>` |

`mac.mesh` opened **from the Mac** answers `421 Loop Detected`: the Mac is the
proxy's own target peer. Use the loopback row there. Each host is a separate
origin with its own projects and its own pairing.

### Mac, local browser

```bash
curl -fsS http://127.0.0.1:3773/.well-known/t3/environment   # 200 = server up
open http://127.0.0.1:3774/                                  # pairing page
```

1. On the page, keep or change the device label and press **Create pairing link**.
2. Open the **local** link it prints (`http://127.0.0.1:3773/pair#token=…`).
   The mesh link above it carries the *same* one-time token for another device.
3. The UI opens at `http://127.0.0.1:3773`. The token is single-use and expires
   after five minutes; mint again if it lapses.
4. Register a checkout and run a turn:
   [worked example](#worked-example-one-mac-checkout-local-and-remote-browser).

If the page is down: `launchctl kickstart -k gui/$(id -u)/org.nix-community.home.t3code-pairing`,
log `~/Library/Logs/T3Code/pairing-stderr`. The local link appears only when the
page runs with `--local-base-url` (set in `nixos-darwin/t3code.nix`; apply with
`make bootstrap`).

### Mac environment from a remote browser

1. Connect the remote machine to NetBird and put its peer in the ops group
   (`netbird_ops_peers` in the wrapper's paas `env.hcl`; a hand-added peer is
   reverted by the next apply).
2. Open `https://mac.mesh.<paas_base_domain>/pairing/` there.
3. Press **Create pairing link** and open the **mesh** link on that same machine.
4. Browse `https://mac.mesh.<paas_base_domain>`. Projects registered on the Mac
   are already listed — registration is server state, not per-browser.

A `403` is the NetBird group gate, not T3. A certificate or DNS failure means the
peer's NetBird session expired (`sudo netbird up`).

### Phone

Same flow as the remote browser, with the NetBird app installed and signed in to
the same account. Details, scope reduction and the CLI fallback:
[Join from a phone](#join-from-a-phone).

To reach the **Contabo worker** instead, use `t3.mesh.<paas_base_domain>` in
every step above. Its pairing page mints on the node, and its projects are the
node's own checkouts.

## Add a project to the stack

A project belongs to the T3 environment that owns its checkout. Register the
path on that server; do not register a Mac path on the Contabo worker or the
reverse.

### macOS project

```bash
cd /path/to/project
t3 project add "$PWD" --title "My project"
t3 thread start . "Summarize this repository" \
  --provider claudeAgent \
  --model deepseek-v4.1-flash \
  --wait --json
```

The local CLI discovers the running server through
`~/.t3/userdata/server-runtime.json`. It does not start a server automatically
and does not need a pairing token on loopback.

### Worked example: one Mac checkout, local and remote browser

Registration is server-side state, not a per-browser setting. Register the path
once on the Mac; every client of that server — the local browser, a paired
phone, a paired remote desktop — then sees the same project and its threads.
Nothing is registered a second time for the remote browser.

**1. Confirm the server is up.** Nix owns it (`org.nix-community.home.t3code`);
do not start a second one.

```bash
curl -fsS http://127.0.0.1:3773/.well-known/t3/environment   # 200 + descriptor JSON
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.t3code   # only if it is down
```

The descriptor's `label` is the environment name the web UI shows, and
`orchestrationProtocolVersion` must be `2` for linked environments.

**2. Register the checkout.** Use the absolute path of the workspace root.

```bash
t3 project add /Users/loic/github.com/org-404/buffet-controlpane \
  --title "Buffet control pane"
# Added project 1dfe1e73-f96f-48a4-a8ef-dd4a3cd15157 (Buffet control pane) at /Users/...
```

`--track <dir>` adds a folder outside the root that the project also works in;
repositories inside the root are found on their own. Do not track the private
wrapper clone. Undo with `t3 project remove <path>` (`--force` also deletes the
project's threads).

**3. Verify the registration from the CLI.**

```bash
t3 thread list --project /Users/loic/github.com/org-404/buffet-controlpane --json
```

`[]` means the project exists and has no threads yet.
`No T3 Code project matches '<path>'` means step 2 did not run against this
server. Then start one real turn:

```bash
cd /Users/loic/github.com/org-404/buffet-controlpane
t3 thread start . "Summarize this repository and list its entry points" \
  --provider claudeAgent --model deepseek-v4.1-flash --wait --json
```

Exit `0` completed, `1` failed, `2` needs input. Keep the project's `AGENTS.md`
in the checkout and follow the checklist below.

**4. Check availability in a browser.**

| Client | URL | Expected |
|---|---|---|
| Browser on the Mac | `http://127.0.0.1:3773` | Pairing wall first; after the local link opens, the project is in the project list |
| Pairing page on the Mac | `http://127.0.0.1:3774/` | Prints a mesh link and a loopback link for the same token ([quick start](#mac-local-browser)) |
| Remote browser (phone, other desktop) | `https://mac.mesh.<paas_base_domain>/pairing/` then `https://mac.mesh.<paas_base_domain>` | Pair once, then the same project list as the local UI |
| Another mesh peer, no token | `curl -fsS https://mac.mesh.<paas_base_domain>/.well-known/t3/environment` | `200` + descriptor = the whole NetBird proxy path works |
| The Mac itself, against `mac.mesh` | `https://mac.mesh.<paas_base_domain>` | `421 Loop Detected` — expected, the Mac is the target peer; use loopback |

The remote browser needs both gates: the peer in the NetBird ops group
(`netbird_ops_peers` in the wrapper's paas `env.hcl`; hand-added peers are
reverted by the next apply) and a T3 pairing minted on the Mac. See
[Join from a phone](#join-from-a-phone).

To exercise the remote path without a phone, probe from the Contabo node, which
is already a mesh peer:

```bash
ssh admin@node.mesh.<paas_base_domain> \
  'curl -sS -o /dev/null -w "HTTP %{http_code}\n" https://mac.mesh.<paas_base_domain>/.well-known/t3/environment'
```

**5. Triage a failed check.**

- `421` on the Mac: not a fault. Use `http://127.0.0.1:3773`.
- `403` from a remote peer: NetBird group gate. The peer is not in the ops group.
- Certificate or DNS failure, or the fake ingress certificate: the Mac's NetBird
  session expired. `sudo netbird up`, then retry.
- Connection refused on loopback: the LaunchAgent is down. Read
  `~/Library/Logs/T3Code/stderr` before restarting it.
- UI shows no projects: the browser is paired to the other environment
  (`t3.mesh` is the node, `mac.mesh` is the Mac). Each host is a separate origin
  with its own projects.

### Contabo worker project

Clone the repository on the worker, authenticate `gh` if the repository is
private, then register the worker-side path:

```bash
ssh admin@node.mesh.<paas_base_domain>
gh auth login                       # once, if GitHub access is needed
gh repo clone <owner>/<repository> ~/project
t3 project add /home/admin/project --title "My project"
```

Keep the private wrapper as a separate checkout when a project needs it. Do not
copy secrets into a repository, T3 settings, MCP arguments or the Nix store.

### Project configuration checklist

1. Keep the project's `AGENTS.md` in the checkout. The shared global context
   tells agents to read it before working.
2. Do not add provider API keys, `ANTHROPIC_BASE_URL` or
   `ANTHROPIC_AUTH_TOKEN` to project files. The host supplies the endpoint and
   credentials.
3. Use `--provider claudeAgent` and a model id served by the gateway. Do not
   substitute T3's `opus` or `sonnet` aliases: they resolve to `claude-*` ids
   that this gateway does not serve.
4. Keep project-specific Claude settings, agents and skills in their normal
   project locations. The shared Nix configuration supplements them; no copy of
   the global settings into each repository is needed.
5. `.vscode/mcp.json` configures VS Code agents separately. The global T3/Claude
   MCP entries are declared in `nixpkgs/claude-code-settings.nix`; the node-only
   Playwright entry is in `nixos/t3code.nix`.
6. Edit Nix, not `~/.t3/userdata/settings.json`. The file stays writable
   (`mutableUserSettings = true`, T3 writes it at runtime), but Nix merges its
   declared keys over it on every activation — manual edits to those keys do
   not survive `make bootstrap` / a deploy.

Use an isolated worktree for changes that must not touch the project checkout:

```bash
t3 thread start . "Implement the requested change" \
  --provider claudeAgent \
  --model deepseek-v4.1-flash \
  --worktree main \
  --branch agent/my-change \
  --wait --json
```

## Join from a phone

Both NetBird authorization and T3 pairing are required. NetBird group
membership alone does not authenticate a browser to T3.

1. Install NetBird on the phone and sign in to the same NetBird account.
2. Add the phone peer to the environment's ops group (`ops-prod` on Contabo).
   On Contabo, peer membership is managed by `netbird_ops_peers` in the private
   wrapper's paas `env.hcl`; a hand-added peer is removed by the next apply.
3. Connect NetBird on the phone.
4. Open the pairing page of the environment you want:
   `https://t3.mesh.<paas_base_domain>/pairing/` (node) or
   `https://mac.mesh.<paas_base_domain>/pairing/` (Mac). Each page mints on
   its own machine and returns a one-time link valid for five minutes.
5. Select **Create pairing link**, then open the generated link on the phone.
   Afterwards, open that environment's host normally (`t3.mesh` or `mac.mesh`).

One browser can hold pairings to several environments: each mesh host is a
separate origin, so the sessions accumulate per host. Pair once per
environment; a second pairing to the same host just replaces that host's
session. The node UI also reaches the Mac through the Terraform-managed
peer link, so one node pairing already covers both machines' agents.

**On the Mac itself, skip the mesh front entirely**: `mac.mesh` answers
`421 Loop Detected` from its own target peer. The local UI still pairs, through
the loopback link printed by the local page `http://127.0.0.1:3774/`
([Mac, local browser](#mac-local-browser)). Only the local `t3` CLI needs no
pairing.

The page does not log tokens. Use the CLI fallback if it is unavailable:

```bash
ssh admin@node.mesh.<paas_base_domain> \
  't3 pair --label phone --ttl 5m'
```

The CLI prints a pairing URL with the node's internal origin; replace that
origin with `https://t3.mesh.<paas_base_domain>/pair#token=<code>`.
`--scope <scope>` can be repeated to reduce CLI token permissions. The default
scope set is broad; use read-only scopes when the phone only needs monitoring.
Do not paste a pairing token into chat, tickets or logs.

From a connected Mac, this checks the complete proxy path without exposing a
token:

```bash
curl -fsS https://t3.mesh.<paas_base_domain>/.well-known/t3/environment
```

A `200` response returns the environment descriptor. A certificate or DNS
failure is a NetBird/proxy problem, not a project or model problem.

## Join from a desktop

### Browser and CLI on the Mac

The local `t3` CLI needs no pairing; the local browser pairs once with the
loopback link from `http://127.0.0.1:3774/`
([Mac, local browser](#mac-local-browser)):

```bash
open http://127.0.0.1:3774/     # create the link, open the loopback one
t3 project add /path/to/project
```

A browser on another desktop follows the same NetBird + pairing flow as a
phone. There is no separate Electron application to install.

### Link the Mac and Contabo environments

Linking lets agents in one environment work in the other.
`linkedEnvironmentsEnabled` is already on on both servers. The topology is
Terraform-managed (next section); `paas t3 apply contabo` reconciles both
directions with no manual codes.

Manual fallback for a single link:

```bash
# 1. Mint on the target (prints a QR + URL).
ssh admin@node.mesh.<paas_base_domain> 't3 pair --label mac-link --ttl 5m'
# 2. Link on the source, through the HTTPS mesh front (plain http is
#    refused off-loopback).
t3 environment link https://t3.mesh.<paas_base_domain> \
  --pairing-code '<code>' --access approval-required
t3 environment list --json
```

Access levels: `read-only`, `approval-required`, `auto-accept-edits`, `auto`,
`full-access`. Select the linked environment in the web UI when starting
remote work; the `t3 thread` CLI has no `--environment` flag (run it over SSH
on the worker for pure-CLI remote runs). Unlink with
`t3 environment unlink <environment-id>` and revoke the connection in the
remote environment's **Settings → Connections**.

### Declarative topology (Terraform)

The whole topology — environments, client exposure and bidirectional machine
links with per-direction access — is declared in
`tf-modules-nix/t3-environments` and managed by `terraform-provider-t3`
(`tf-providers/t3`, built by `nix build .#t3-provider`, wired through
home-manager's `~/.terraformrc` dev_overrides). Create mints a one-time
pairing code on the target over HTTP and links from the source over the
WebSocket orchestration API; destroy unlinks and ends the session at the
peer. No SSH, no remote CLI, no codes in state or logs.

The same unit manages each server's GitHub source-control token
(`t3_github_token`, `github_tokens` input): the wrapper's existing `gh_token`
SOPS secret is written through `server.updateSettings` into the server's
secret store (reads are redacted, so Terraform checks presence only). This
needs the `settings:write` scope on both bearer sessions — the node's Nix
activation reissues its session when the scope is missing; the desktop
session must be reissued once with the command below.

The same unit also registers **organization repositories as projects on
every environment** (`t3_project`, nested `tf-modules-nix/t3-projects`
module). `github_orgs` is the activation switch — the wrapper unit lists
`["org-404", "loic-roux-404"]`; the empty default creates nothing. Each
repository found by GitHub search (`user:<account>`, private repos included
via `github_token`) lands at `<workspace_root>/<owner>/<repo>` on each
machine: an existing checkout at that path is adopted, a missing one is
cloned through the server's own source-control integration
(`sourceControl.cloneRepository`, protocol `https` with the server's GitHub
token). `path_overrides` maps renamed repositories to their legacy directory
names; `ignored_repos` skips repositories. Registration needs
`orchestration:operate` and cloning `source-control:write` on both bearer
sessions (the node reissues automatically; the desktop command below
includes them). Destroy unregisters only — checkouts stay on disk. Sync
between the two machines stays git push/pull: T3 matches cross-environment
projects by repository, so agents on either side can work the same repo
(`environmentId` on the thread tools).

The topology is the wrapper unit `terragrunt/t3/contabo` (installed by
`paas init` / `make update`), applied from the desktop:

```bash
# 1. Desktop secret, once a year. Issue ON the desktop; the clipboard keeps
#    the token out of shell history and argv.
t3 environment name                            # the desktop's T3 environment name
t3 auth session issue --scope access:read --scope access:write \
  --scope orchestration:read --scope settings:write \
  --scope orchestration:operate --scope source-control:write \
  --ttl 8760h --label terraform --token-only | pbcopy
sops secrets/prod.yaml   # add: t3_desktop_token: "<paste>"
                         #      t3_desktop_name:  "<t3 environment name>"

# 2. Node session: nothing to do. The network layer's Nix activation
#    (t3TerraformSession) issues it; the deploy reads it back over its SSH
#    as the sensitive t3_terraform_token output, wired through the unit's
#    network dependency.

# 3. Apply (needs the network layer applied and the mesh up on the desktop).
paas t3 apply contabo
paas tg t3/contabo output -json links          # desired edges + live records
```

CI never applies `t3/contabo`: the desktop's own server is one of the two
environments and runners cannot reach it. The node→desktop edge needs the
desktop's mesh front (`mac.mesh.<domain>`, paas layer `enable_t3_desktop`).

- `environments` declares each `t3 serve` worker: `name`, the `url` peers
  use, `exposure` (`public` = a public hostname such as `t3.mesh.<domain>`;
  `private` = loopback, LAN or mesh IP; verified against the URL), and
  optional `api_url` where Terraform talks to it (the desktop unit sets
  loopback since it runs on that machine). It opens no firewall and never
  enables T3 Connect — the NetBird gate stays the access control.
- `tokens` (sensitive): per-machine bearer sessions. The node's comes from
  the network layer output `t3_terraform_token` (issued at Nix activation,
  reissued automatically on expiry); the desktop's from wrapper SOPS
  (`t3_desktop_token`, rotate by re-issuing + `t3 auth session revoke`).
- Environment names are Nix-owned on the node (the hostname) and
  operator-owned on the Mac (set in the T3 UI); links are verified against
  the declared target name (`expected_label`), not renamed.
- `machine_links`: `source`, `target`, `direction`
  (`outbound` | `inbound` | `bidirectional`) and independent
  `outbound_access` / `inbound_access`. Bidirectional is two one-way links.
- `inbound_ceilings` is the receiving side's allowlist: peer environment
  NAME → maximum access. Absent peer or excess grant fails at plan time;
  the empty default refuses every inbound link.
- Idempotent: an unexpired same-access link is adopted untouched; access
  changes and `force_relink = true` replace it (unlink + fresh pairing);
  removing an entry unlinks and revokes the peer session. Renew before the
  30-day inactivity expiry with `force_relink = true`.
- Pairing codes are minted and consumed inside one apply, never stored.
- The wire protocol is internal to T3: re-run `tests/t3-provider.sh` after
  every t3 pin bump.

Tests: `tests/t3-provider.sh` (two throwaway `t3 serve` instances, real
apply / idempotent plan / destroy), the provider's Go unit tests
(`nix build .#t3-provider` runs them) and the module's
`t3-environments.tftest.hcl` (plan-level, no machine reached).

## CLI cheat sheet

### Projects and threads

```bash
# Project registration
t3 project add /path/to/project --title "My project"
t3 project rename /path/to/project "New title"
t3 project remove /path/to/project
# Destructive: also deletes every thread in the project
t3 project remove /path/to/project --force

# Start in the current project; - reads the prompt from stdin
t3 thread start . "Review the current diff" \
  --provider claudeAgent --model deepseek-v4.1-flash --wait --json
printf '%s\n' "Explain the Terraform dependency order" | \
  t3 thread start . - --provider claudeAgent --model deepseek-v4.1-flash --wait --json

# Read and continue existing work
t3 thread list --project . --json
t3 thread show <thread-id> --messages 20 --json
t3 thread send <thread-id> "Run the focused tests" --wait --json

# Discover and inspect environments
t3 status --json
t3 environment list --json
t3 environment link --help
t3 environment unlink <environment-id>
t3 trace summary
```

With `--wait`, exit status `0` means completed, `1` means failed and `2` means
the agent needs input. JSON output contains `threadId`, `runId`, `status`,
`reply` and `error`. Sending to a busy thread queues the message as its next
turn; it does not interrupt the active turn.

### Services and logs

```bash
# Rebuild the macOS configuration from the working tree
make bootstrap

# Restart macOS services when diagnosing a stale process
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.t3code
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.t3code-pairing
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.litellm
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.rtk-proxy

# macOS logs
tail -n 50 ~/Library/Logs/T3Code/stderr
tail -n 50 ~/Library/Logs/T3Code/pairing-stderr
tail -n 50 ~/Library/Logs/Litellm/stderr
tail -n 50 ~/Library/Logs/RtkProxy/stderr

# Contabo worker services and logs
ssh admin@node.mesh.<paas_base_domain> \
  'systemctl --user is-active t3code t3-pairing-ui playwright-mcp-tunnel; journalctl --user -u t3code -n 50 --no-pager'
ssh admin@node.mesh.<paas_base_domain> 'systemctl --user restart t3code'
```

Do **not** run `t3 service install`, `t3 service start`, `t3 update` or `t3 up`
to replace this setup. They create a second, self-managed service or remote
access path; Nix and NetBird already own those responsibilities here.

After a LiteLLM master-key rotation, restart the node `t3code` service: it
reads the key at startup. The mesh URL remains stable across Service and pod
recreation.

### Direct Claude CLI on the worker

T3 injects the mesh endpoint and token into its Claude children. For a direct
interactive `claude` invocation on the worker, load the same environment first:

```bash
gateway="$(t3code-gateway-env)"
eval "$gateway"
claude
```

Never run `t3code-gateway-env` un-evaluated in a log or print the resulting
environment: its output contains the LiteLLM master key.

## Agent-provided tools

T3 launches the full Claude Code CLI rather than a reduced chat adapter. File,
shell, search and agent capabilities therefore come from Claude Code and remain
subject to its permissions, the project configuration and the remote access
level. Nix adds the following MCP servers, language servers, plugins and skills.

### MCP servers

| Server | Where | Purpose | Requirements and boundaries |
|---|---|---|---|
| Context7 | Mac and worker | Current library documentation and code examples | Launched with `npx @upstash/context7-mcp`; uses the process environment for optional credentials |
| Chrome DevTools | Mac and worker | Browser navigation, DOM inspection, screenshots, console/network inspection, performance and memory diagnostics | Launched in isolated mode with memory debugging enabled; needs a usable Chrome runtime |
| Parallel Search | Mac and worker | Web search and page retrieval through `https://search.parallel.ai/mcp` | Requires `PARALLEL_API_KEY`; `mcp-remote` expands it from the process environment |
| Playwright | Contabo worker only | Browser automation backed by the cluster Playwright MCP Service | `http://127.0.0.1:8931/mcp` through a loopback-only `kubectl port-forward`; Chromium is configured with a 60-second idle timeout |

The Playwright endpoint is unauthenticated. Keep its Service ClusterIP-only and
the tunnel on loopback. The service account has token automount disabled.

Both T3 launchers source optional `gh-token.env`, `parallel-api-key.env` and
`context7-api-key.env` files from `~/.config/sops-nix/`. Values enter the
process environment, never settings JSON or command-line arguments. macOS
renders these files through its existing SOPS configuration. **NixOS currently
only sources files that already exist; it does not provision those three MCP
credential files.** A missing node credential therefore disables the
corresponding authenticated capability rather than making a secret appear.

### Language servers

These servers are available to Claude Code through `lspServers`:

| Language/files | Server command |
|---|---|
| Nix | `nil` |
| Fish | `fish-lsp` |
| Go | `gopls serve` |
| TypeScript, TSX, JavaScript, JSX | `typescript-language-server --stdio` |
| Java | `jdtls` |
| Python | `pyright-langserver --stdio` |
| Terraform and tfvars | `terraform-ls serve` |
| YAML | `yaml-language-server --stdio` |
| TOML | `taplo lsp stdio` |
| Bash | `bash-language-server start` |
| JSON | `vscode-json-language-server --stdio` |

The worker also installs `gh`, Node.js and TypeScript. Terraform,
Terragrunt, SOPS, kubectl and the other platform CLIs are supplied by the
project dev shell where applicable; a language server is not a replacement for
its corresponding CLI.

### Project-only VS Code agent tools

The repository's `.vscode/mcp.json` provides a separate tool set to VS Code
custom agents. These entries are **not** automatically added to the headless
worker, and each custom agent receives only the tools listed in its agent
definition.

| MCP server | Provided capability | Configuration/boundary |
|---|---|---|
| `kubernetes` | Read-only cluster resources | Started with `--read-only` and `${env:KUBECONFIG}`; run `make login` or `make login ENV=contabo` first |
| `terraform` | Terraform/Terragrunt planning, validation and inspection | Uses `terraform-mcp-server`; apply operations remain explicit operator actions |
| `agent-lsp` | Multi-language LSP orchestration | Covers Nix, Terraform, YAML, Bash, JSON, Dockerfile, Helm, HTML, CSS, TypeScript/TSX and JavaScript/JSX; requires `agent-lsp` and the language-server binaries on `PATH` |
| `github` | GitHub repository, team and API debugging | Uses `GITHUB_PERSONAL_ACCESS_TOKEN` from the environment |
| `parallel-search` | Web search and retrieval | Uses `PARALLEL_API_KEY` directly as an HTTP header |
| `chrome-devtools` | Browser automation and diagnostics | Separate VS Code instance of the Chrome DevTools MCP server |

Agent source definitions live in `agent/agents/`.
The default dev shell runs `make skills-update agents-update`: skills install
through `skills-lock.json`, while agents are mirrored into `.github/agents/`,
`.claude/agents/` and `.agents/agents/`. The role and routing catalog is in
`AGENTS.md`.

### Plugins and skills

Enabled plugin marketplaces:

- `caveman` — token-efficient response, review and commit workflows.
- `ponytail` — minimal-change implementation and review workflows.
- `system-design-skills` — system design and architecture workflows.

Additional Nix-provided skills:

- `core-typescript`
- `architecture-and-design`
- `react`
- `implementation-functional-patterns`
- `implementation-design-patterns`

Repository skills install from `agent/skills/` through `skills-lock.json`.
Adding a skill needs a new directory there, then `nix develop` or `make
skills-update`. Project checkouts also keep their own skills and agents
available in addition to these global entries.

### Permission layers

1. **NetBird identity** controls who can reach the node T3 front.
2. **T3 pairing scopes and linked-environment access** control what that remote
   client may ask the environment to do.
3. **Claude Code permissions** control agent tool execution. The shared default
   is `auto`, with explicit denies for reading secret/state files, SOPS
   decryption commands and direct host `darwin-rebuild switch` /
   `nixos-rebuild switch` commands.

These layers do not replace one another. In particular, NetBird's `All` group
on the LiteLLM service only makes the gateway reachable; the LiteLLM master key
is still mandatory, and the T3 worker remains ops-only.

## LiteLLM gateway features

The same `nixpkgs/litellm-gateway.nix` builds the macOS gateway configuration
and the cluster container image. Model ids, aliases, routing and fallback
behavior therefore stay aligned.

### API surfaces and access

| Feature | Behavior |
|---|---|
| Anthropic-compatible endpoint | `/v1/messages`, used by Claude Code |
| OpenAI-compatible endpoint | `/v1/chat/completions`, used by OpenAI-compatible clients |
| Supabase Responses bridge | `gpt-6-luna` accepts Supabase's Responses API calls and maps them to the configured frontier model plus failover |
| Shared model catalog | `/v1/models` lists the enabled aliases and direct models |
| Health check | `/health/liveliness` |
| Admin UI | Disabled |
| macOS access | `127.0.0.1:4000`, no authentication because only loopback is trusted |
| Cluster access | `https://litellm.mesh.<paas_base_domain>`, any connected mesh peer may reach it but the master key is mandatory |

LiteLLM is the only provider-facing proxy. On macOS, rtk-proxy normalises
Claude traffic before LiteLLM; it does not call model providers itself.
Provider keys are read from SOPS-backed environment variables at startup and
are not written into the generated gateway configuration.

Useful checks:

```bash
curl -fsS http://127.0.0.1:4000/health/liveliness
curl -fsS http://127.0.0.1:4000/v1/models

# Probe every locally served model id and fail if one does not answer
S=agent/skills/zen-model-onboarding/scripts/zen-models.py
$S gateway
$S gateway --json

# Compare the live OpenCode catalog with configured models
$S list --base both
$S configured
```

The `zen-models.py` helper reads required credentials without printing them.
Only chat-completions-capable upstream model ids can be served directly.
Responses-only ids fail upstream with `ModelProtocolUnsupported`; do not add
them merely because they appear in a provider catalog.

### Provider priority and enablement

`paas.aiStack.providerOrder` controls both which providers are enabled and
which one is tried first. The default is:

```nix
[ "alibaba" "opencode" "zai" ]
```

- An omitted provider is disabled: its models, aliases and fallback edges are
  removed, and its API key is not required on macOS.
- The first enabled provider heads each automatic-routing tier.
- Other enabled providers become fallbacks in the listed order.
- Change the order to rotate priority when a quota resets or a provider is
  unhealthy. Apply it with `make bootstrap` on macOS; the cluster image uses
  the gateway's default order.

### `auto` complexity router

The `auto` model classifies requests into four tiers. With OpenCode enabled it
uses the configured open-source classifier; otherwise it uses the local
heuristic classifier. Classification failure falls back to the default
COMPLEX model.

| Tier | Alibaba | OpenCode Zen | Z.ai |
|---|---|---|---|
| SIMPLE | `alibaba/deepseek-v4.1-flash-1017` | `deepseek-v4.1-flash` | `GLM-5.3-FLASH` |
| MEDIUM | `alibaba/glm-5.4` | `glm-5.4` | `GLM-5.4` |
| COMPLEX | `alibaba/qwen4-max` | `kimi-k3.1-pro` | `GLM-5.4` |
| REASONING | `alibaba/qwen4-max` | `kimi-k3.1-pro` | `GLM-5.4` |

Claude Code's `opusplan` setting maps its Opus and Sonnet classes to `auto`.
Haiku, subagents and client-side auto-mode classification use
`alibaba/deepseek-v4.1-flash-1017` in the shared configuration.

### Direct ids and aliases

| Provider/group | Served ids |
|---|---|
| OpenCode Zen | `kimi-k3.1-pro`, `deepseek-v4.1-flash`, `glm-5.4` |
| OpenCode 1M aliases | `kimi-k3.1-pro[1m]`, `deepseek-v4.1-flash[1m]`, `glm-5.4[1m]` |
| Z.ai | `GLM-5.4`, `GLM-5.3-FLASH` |
| Z.ai Claude aliases | `glm-5.3-flash`, `glm-5.3-flash[1m]` |
| Alibaba | `alibaba/qwen4-max`, `alibaba/deepseek-v4.1-flash-1017`, `alibaba/glm-5.4` |
| Application/router aliases | `auto`, `gpt-6-luna` |

`[1m]` is a Claude Code context-accounting suffix, not an upstream model id;
the gateway strips it before calling the provider. `gpt-6-luna` is a local
Supabase compatibility alias, not a claim that the upstream Luna model is
available. With OpenCode enabled it maps to `kimi-k3.1-pro` with
`deepseek-v4.1-flash` as failover; without OpenCode it follows the enabled
COMPLEX provider chain.

### Failover behavior

- Direct models and aliases inherit fallback chains for their capability tier.
- `auto` tries tier candidates in `providerOrder`.
- Gateway same-model retries are disabled (`num_retries = 0`) so a `429` or
  `5xx` can fail over immediately. Claude Code's own retry setting is separate.
- Unsupported client parameters are dropped by the gateway.
- In-flight budget reservation is disabled for this single-user gateway.
- The stock HTTPX transport is retained so truncated upstream streams surface
  as errors that clients can retry instead of silent partial responses.
