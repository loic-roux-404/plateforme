# AI environment: T3 Code + Claude Code

The AI environment runs **T3 Code as a headless server**, with **Claude Code as
its only agent provider**. The T3 web UI works in desktop and phone browsers;
the `t3` CLI manages projects, threads and linked environments. No Electron
desktop application is installed on either macOS or the Contabo worker.

Nix owns the packages, services and declarative settings. The commands below
match the pinned T3 Code 0.1.6 CLI; check `t3 <command> --help` after a version
change because the pairing protocol and CLI can change together.

## Architecture

```mermaid
flowchart LR
  subgraph mac["macOS control host"]
    t3mac["T3 serve<br/>127.0.0.1:3773"]
    claude["Claude Code"]
    rtk["rtk-proxy<br/>127.0.0.1:8080"]
    local["LiteLLM<br/>127.0.0.1:4000"]
    t3mac --> claude
    claude --> rtk --> local
  end

  subgraph node["Contabo NixOS worker"]
    t3node["T3 serve<br/>flannel.1:3773"]
    nodeclaude["Claude Code"]
    t3node --> nodeclaude
  end

  browser["Desktop browser or CLI"] --> t3mac
  phone["Phone or remote browser"] --> proxy["NetBird reverse proxy<br/>ops-only"]
  proxy --> t3node
  t3mac -. "linked environment" .-> proxy
  nodeclaude --> mesh["LiteLLM<br/>litellm.mesh.domain"]
  local --> providers["OpenCode Zen<br/>Z.ai<br/>Alibaba"]
  mesh --> providers
```

| Component | macOS | Contabo worker |
|---|---|---|
| T3 listener | `127.0.0.1:3773` | The node's `flannel.1` address, port `3773` |
| Service owner | home-manager LaunchAgent `org.nix-community.home.t3code` | `systemd --user` service `t3code`, with lingering enabled for `admin` |
| Remote entry point | Local browser/CLI; optional linked environments | `https://t3.mesh.<paas_base_domain>` through the ops-only NetBird reverse proxy |
| Model path | Claude Code → rtk-proxy → local LiteLLM | Claude Code → mesh LiteLLM with its master key |
| Settings | `nixos-darwin/t3code.nix` and `nixos-darwin/claude-code.nix` | `nixos/t3code.nix` |
| Shared agent configuration | `nixpkgs/claude-code-settings.nix` | Same file, without the macOS rtk hook or local endpoint |

The node's T3 port is not bound to its public or NetBird interface. The reverse
proxy supplies both HTTPS and the NetBird group gate. The agent itself runs as
`admin`, which has passwordless sudo on the node: **a remote T3 session is
root-equivalent on production**.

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
6. Edit Nix, not `~/.t3/userdata/settings.json`. T3 sets
   `mutableUserSettings = false`, so that file is a read-only store symlink on
   both hosts. On macOS, Claude's settings file is writable, but declaratively
   managed keys still win at the next `make bootstrap`.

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
4. Open `https://t3.mesh.<paas_base_domain>/pairing/` on the phone (or on a
   desktop and copy the result to the phone). The small page calls the local
   T3 CLI on the worker and returns a one-time link valid for five minutes.
   The existing ops-only NetBird service protects the page; no new hostname,
   certificate SAN or public admin ingress is added.
5. Select **Create pairing link**, then open the generated link on the phone.
   Afterwards, open `https://t3.mesh.<paas_base_domain>` normally.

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

The existing local server needs no pairing:

```bash
open http://127.0.0.1:3773
t3 project add /path/to/project
```

A browser on another desktop follows the same NetBird + pairing flow as a
phone. There is no separate Electron application to install.

### Link the Mac agents to the Contabo environment

Linking lets agents started in the Mac environment work in the remote
environment. `linkedEnvironmentsEnabled` is already enabled on both servers.

### Pair the desktop with the `paas` CLI

Bootstrap configures only the local host. Pairing is deliberately a separate,
post-deploy operation: `make bootstrap` never reads cloud state, needs a
node-provisioned secret, or calls the worker. After cloud, network and paas are
applied and the local T3 server is running, run this from the private wrapper:

```bash
nix run github:loic-roux-404/plateforme#paas -- t3 pair contabo --label desktop --ttl 5m --access approval-required
t3 environment list --json
```

The command checks NetBird first and runs
`sudo netbird up --disable-auto-connect=false` when needed (SSO may open a
browser). It then reads the existing cloud/paas state, mints a one-time code
through SSH, and links the local T3 server without printing the credential.
Re-running it is safe: an existing mesh URL is skipped. It never applies
Terraform. Bootstrap does not log into NetBird; the pairing command handles
that explicitly when needed.

The manual link below remains the fallback.

1. On the worker, mint a pairing code:

   ```bash
   ssh admin@node.mesh.<paas_base_domain> \
     't3 pair --label mac-link --ttl 5m'
   ```

2. On the Mac, link through HTTPS and require approval for remote actions:

   ```bash
   t3 environment link https://t3.mesh.<paas_base_domain> \
     --pairing-code '<code>' \
     --access approval-required
   t3 environment list --json
   ```

3. Select the linked environment in the T3 web UI when starting remote work.
   The pinned `t3 thread` CLI has no `--environment` flag. For a pure-CLI remote
   run, execute `t3 thread ...` over SSH on the worker instead.

Available link access levels are `read-only`, `approval-required`,
`auto-accept-edits`, `auto` and `full-access`. Prefer `approval-required` for
the production worker. Unlink locally with
`t3 environment unlink <environment-id>` (get the ID from
`t3 environment list`); revoke the corresponding connection in the remote
environment's **Settings → Connections** to end its session there too.

Plain HTTP links are accepted only for loopback and supported tailnet
addresses. Use the NetBird reverse-proxy HTTPS URL for this stack.

### Declarative topology (Terraform provider)

Hand pairing is the quick path for one link. The whole topology —
environments, client exposure and bidirectional machine links with
per-direction access — is declared in `tf-modules-nix/t3-environments` and
managed by `terraform-provider-t3` (`tf-providers/t3`, built by
`nix build .#t3-provider`, wired through the devShell's
`TF_CLI_CONFIG_FILE` dev_overrides). Links are native Terraform resources:
create mints a one-time pairing code on the target over HTTP
(`POST /api/auth/pairing-token`) and links from the source over the
WebSocket orchestration RPC (`peerLinks.link`); read refreshes via
`peerLinks.list`; destroy unlinks and ends the session at the peer. No SSH
and no remote CLI — both calls use the mesh URLs.

The topology is the wrapper unit `terragrunt/t3/contabo` (installed by
`paas init` / `make update`), applied from the desktop:

```bash
# 1. Desktop secret, once a year. Issue ON the desktop; the clipboard keeps
#    the token out of shell history and argv.
t3 environment name                            # the desktop's T3 environment name
t3 auth session issue --scope access:read --scope access:write \
  --scope orchestration:read --ttl 8760h --label terraform --token-only | pbcopy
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
  use and `exposure` (`public` = a public hostname such as
  `t3.mesh.<domain>`, which T3's client labels "Reachable from anywhere";
  `private` = loopback, LAN or mesh IP). The module verifies the declared
  exposure against the URL and refuses a mismatch. It opens no firewall and
  never enables T3 Connect — the NetBird gate stays the access control.
  `api_url` (optional) is where Terraform talks to a server when it differs
  from `url`: the desktop unit sets loopback (`http://127.0.0.1:3773`) since
  it runs on that machine, while `url` stays the address peers use.
  `tokens` (sensitive) carries the per-machine bearer sessions: the node's
  from the network layer output `t3_terraform_token` (issued at activation,
  rotated by re-running the network apply after expiry), the desktop's from
  wrapper SOPS (`t3_desktop_token`).
- Environment names are Nix-owned on the node
  (`userSettings.environmentName = networking.hostName`) and operator-owned
  on the Mac (set in the T3 UI); the module verifies each link against the
  declared target name (`expected_label`) instead of setting it.
- `machine_links` declares links: `source`, `target`, `direction`
  (`outbound` | `inbound` | `bidirectional`) and independent `outbound_access`
  / `inbound_access`. Bidirectional is two one-way links (T3 links do not
  chain), each a separate resource.
- Reverse-link acceptance is an explicit allowlist, not auto-approval:
  `inbound_ceilings` maps each receiving environment to the peers (by
  environment NAME) it accepts and their access ceiling. A peer absent from
  it, or a grant above the ceiling, fails at plan time. The empty default
  refuses every inbound link. (Replaces the old `paas.t3.acceptInbound` Nix
  allowlist: the mint now runs over the target's API, which reads no
  allowlist of its own.)
- Idempotent: an unexpired link with the same access is adopted untouched (no
  code minted); access changes and `force_relink = true` replace the link
  (unlink + fresh pairing); removing a `machine_links` entry unlinks it and
  revokes the session on the peer. Re-apply is a no-op. Renew before the
  30-day inactivity expiry with `force_relink = true`.
- Pairing codes are minted inside one apply, consumed immediately, and never
  stored in SOPS, nix, the Terraform state or the logs. Bearer sessions ARE
  long-lived secrets: the Mac's in wrapper SOPS (rotate by re-issuing and
  revoking the old session, `t3 auth session revoke`); the node's in the
  network layer state (sensitive output) and a 0600 file on the node —
  activation reissues automatically when it expires or the file is lost.
- The wire protocol is internal to T3 (verified against 0.1.17): re-run
  `tests/t3-provider.sh` after every t3 pin bump.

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
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.litellm
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.rtk-proxy

# macOS logs
tail -n 50 ~/Library/Logs/T3Code/stderr
tail -n 50 ~/Library/Logs/Litellm/stderr
tail -n 50 ~/Library/Logs/RtkProxy/stderr

# Contabo worker services and logs
ssh admin@node.mesh.<paas_base_domain> \
  'systemctl --user is-active t3code playwright-mcp-tunnel; journalctl --user -u t3code -n 50 --no-pager'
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

Agent source definitions live in `.agents/local-skills/agents/`.
`make agents-update` mirrors them into `.github/agents/` for VS Code and
`.claude/agents/` for Claude Code. The role and routing catalog is in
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

Project skills and custom agents remain available from the project in addition
to these global entries.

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
S=.agents/local-skills/zen-model-onboarding/scripts/zen-models.py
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
