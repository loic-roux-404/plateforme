---
title: "T3 Code CLI-only needs a serve LaunchAgent, and node claude must use the litellm ClusterIP"
author: Loic-roux-404
date: 2026-12-23
branch: main
cost: { minutes: 176, tokens: 2784838 }
id: l-2082da9e
scope: repo
status: active
src: agent
touches:
  - ".agent/scratchpad.md"
  - nixos-darwin/t3code.nix
  - flake.nix
  - nixpkgs/litellm-gateway.nix
  - sops-defaults/darwin.yaml
  - flake.lock
  - tf-modules-services/litellm/main.tf
  - tf-root-paas/main.tf
  - nixos-options/default.nix
  - nixos-darwin/litellm.nix
---

## Decided
- T3 Code on the Mac is CLI-only: a home-manager LaunchAgent runs `t3 serve --host 127.0.0.1 --port 3773` (label org.nix-community.home.t3code). The `t3 thread` CLI never auto-spawns a server — it discovers the running one via ~/.t3/userdata/server-runtime.json. Local CLI needs no pairing: it self-issues a short-lived full-access MCP session and revokes it on exit.
- Package = pinned nixpkgs-unstable `t3code.override { enableClaude = true; claude-code = unstablePkgs.claude-code; enableCodex = false; enableResourceMonitor = false; }` — the wrapper prefixes claude onto every t3 binary's PATH. `pkgs.t3` is an unrelated tee tool; never use that attrname.
- No t3.json needed: defaultThreadEnvMode built-in default is already "local" (fresh worktrees miss the gitignored secrets clone).
- Node-side claude (future Contabo worker) must use the litellm ClusterIP http://10.43.182.162:4000 + master key, NOT the mesh hostname. The master key is NOT in SOPS: random_password in tf-modules-services/litellm, k8s secret litellm-env key LITELLM_MASTER_KEY, apps/contabo state output litellm_master_key.
- Prod gateway live-verified 2026-12-23: Mac mesh https://litellm.mesh.404-tools.xyz health 200, Bearer catalog 14/14 ids match nixpkgs/litellm-gateway.nix; node ClusterIP health 200, no-key 401 on /v1/models and /v1/messages. Contabo SSH admin@100.94.224.89 (mesh) works first try.
- Node worker binds 127.0.0.1:3773 and the Mac drives it over SSH (`ssh admin@100.94.224.89 't3 thread ...'`). `t3 environment link http://<netbird-ip>` is refused by t3: plain http is only allowed for loopback or tailnet (*.ts.net). A mesh-IP bind would expose the unpaired web UI/descriptor/OAuth registration without enabling links. Linking later needs TLS in front of the loopback server.
- nixos/t3code.nix is imported ONLY in deployContabo. Node pkgs (srvos nixpkgs rev) already ships t3code 0.1.6 + claude-code 2.1.318 — no unstable specialArgs needed.
- users.users.admin.linger = true so the user manager survives the deploy SSH session; systemd.user.services.t3code wantedBy default.target.
- Gateway env at unit start via sudo kubectl (admin already NOPASSWD ALL): ClusterIP from svc litellm, master key from k8s secret litellm-env (key is NOT in SOPS). Rotation or Service recreation needs `systemctl --user restart t3code`.
- Mac thread command that works (verified live, status completed): `t3 thread start <path> "msg" --provider claudeAgent --model deepseek-v4.1-flash --wait --json`. Provider instance id is claudeAgent; unknown model ids pass through to claude unchanged — use gateway ids, not opus/sonnet aliases (t3 resolves those to claude-* catalog slugs the gateway does not serve).
- t3 `environment link` needs https or loopback/tailnet (*.ts.net, fd7a:115c:a1e0::/48). NetBird has no certificate feature and no ts.net equivalent, so TLS must come from a reverse proxy or a cert on the node.
- Chosen: reuse tf-modules-k8s/netbird-proxy UNCHANGED (its own NetBird reverse proxy pod + the cert-manager netbird-proxy-tls cert). The node worker becomes a sixth NetBird-Only service, t3.mesh.<domain>, via tf-root-paas node_admin_services, with a Proxy-Cluster direct-upstream target on the node's flannel.1 address (10.42.1.0). ops-only: it runs code as the node's admin user. enable_t3_worker gates it (default off); node_pod_ip carries the address.
- Why flannel.1: live node iptables end in `cali-wl-to-host ... DefaultEndpointToHostAction -j ACCEPT`, so pods reach the node's flannel address on any port with no firewall change, while mesh peers have no route to it. The proxy's group gate is the only door. The node unit resolves the address at start (`ip -4 -o addr show dev flannel.1`), never hardcodes it.
- node.mesh.<domain> added as the node's generic mesh name (netbird_dns_record.node), next to kube.mesh.
- Node worker t3code comes from `import inputs.nixpkgs-unstable { inherit (pkgs) config system; }`, not node pkgs: at the node's nixpkgs rev, `t3code-unwrapped` and `electron-44.9.3` are NOT in cache.nixos.org for x86_64-linux, so every network/contabo apply tried to compile the Electron desktop build on the prod node (12 GB, no swap, shared with RKE2) and never finished. At nixpkgs-unstable the whole closure IS cached (verified per path with `nix path-info --store https://cache.nixos.org <outPath>`). Two interrupted applies left ~46G of build debris on the node.
- CLI-only install = `pkgs.symlinkJoin { paths = [ t3code ]; postBuild = rm bin/t3code-desktop, $out/Applications, $out/share/applications, *.desktop }`. Verified on both machines: the profile exposes only `t3`.
- `T3CODE_LOG_LEVEL` must be `Info` (capital I): the schema accepts only All|Fatal|Error|Warn|Info|Debug|Trace|None. `info` makes `t3 serve` exit 1 on every start; the unit looks active but never binds. The error is only visible in `journalctl --user -u t3code`.

## Tried and ruled out
- Mesh hostname on the node: double-blocked — node setup key has no auto_groups (node only in All), the litellm reverse-proxy service gates ops-prod/ci (403), and the node NetBird client runs DisableDNS so the hostname does not resolve there. Hand-adding the node to ops-prod is reverted by the next paas apply (peers list authoritative).
- `t3 service install` / `t3 update`: the self-managed launchd agent (com.t3tools.t3code.service) fights the HM-owned agent; nix owns the lifecycle.
- workflowsEnabled / `t3 workflow` from early research: absent in 0.1.6 (grep of server dist + --help). Do not plan CI around them at this pin.
- Workflow resume to re-run the critic: denied — the script's probe prompt contained a `sops -d` instruction against user deny rules; not circumvented. Authenticated POST /v1/messages left to the operator.
- Inline `eval "$(t3code-gateway-env)"`: masks substitution failure (empty string, eval returns 0) so the server would start with no gateway env and never retry. Assignment must be a separate command so set -e aborts and systemd retries.
- ANTHROPIC_DEFAULT_SUBAGENT_MODEL / ANTHROPIC_DEFAULT_AUTO_MODE_MODEL: not real Claude Code variables. Correct name is CLAUDE_CODE_SUBAGENT_MODEL (Mac config already uses it); Mac sets no AUTO_MODE model var.
- MemoryMax on the unit: would kill the server together with in-cgroup agents. Agent caps come from t3's own systemd-run --user scopes (MemoryHigh 6G / MemoryMax 8G on the 12G node, oom_score_adj 800).
- NetBird policy + firewall work for 3773: unnecessary with a loopback bind. The repo has no node-targeted NetBird policy and the account Default policy state is unknown.
- Reverse-proxy Peer target (proxy dials the node over WireGuard): forces t3 to listen on the mesh IP, so any peer with a policy to the node can hit the unpaired surface (web UI, descriptor, OAuth registration) and bypass the group gate. Proxy peer IPs are unstable (in-memory identity per restart), so a source-IP firewall rule cannot compensate.
- Setting enable_t3_worker in the wrapper's paas/contabo/env.hcl before the pin bump: it would be an undeclared variable for the locked pin and break every pinned paas apply. Add it after committing and bumping the pin, or use PLATFORM_DIR.
- Asserting access_groups == [netbird_group.ops[0].id] at plan time: the mock provider leaves resource ids "(not yet known)", so the condition fails. Assert the group COUNT (1 = ops-only).
- `t3code.overrideAttrs (old: { postBuild = old.postBuild + "rm ..." })`: never ran. symlinkJoin interpolates its postBuild ARG into buildCommand at call time, and the structuredAttrs builder executes only buildCommand, so an overrideAttrs postBuild is dead code. Use a fresh `pkgs.symlinkJoin` with its own postBuild.
- Watching terraform to diagnose a stuck apply: `terraform_data.deploy` prints "Still creating" with output suppressed for 8+ minutes. Real diagnosis = per-path cache queries plus `ls -t /nix/store | head` on the node.

## Watch out
- launchd agents get no shell env: the wrapper sources ~/.config/sops-nix/{gh-token,parallel-api-key,context7-api-key}.env and sets PATH including /etc/profiles/per-user/<user>/bin (claude wrapper's rtk hook + npx MCP servers). GRAFT_* stays shell-only — trail deep builds inside t3 threads will not route to litellm.
- `t3 thread start` needs a registered project: `t3 project add <path>` once, or serve with --auto-bootstrap-project-from-cwd. Exit codes: 0 completed, 1 failed, 2 needs input; --json prints {threadId,runId,status,reply,error} even on failure.
- Standalone home.activationPackage build fails on a pre-existing sops-defaults/darwin.yaml gap: alibaba_token_api_key missing (litellm.nix requires it). Wrapper bootstrap unaffected.
- Contabo worker prereqs (2026-12-23): Linger=no, no claude/t3/node on the node; the nix profile bin IS on the non-interactive SSH PATH. Headroom: 6 vCPU, ~6.4 GiB available RAM, 142 G disk free.
- 0.1.x churn: pin via flake.lock; the pairing/CLI protocol is version-sensitive (IncompatibleServerProtocolError).

In the code: nixos-darwin/t3code.nix (module), flake.nix homeManagerModules list; tf-modules-services/litellm/main.tf:13-16,147-166; tf-root-paas/main.tf:30-36,374-402; nixos-options/default.nix:140-144 (DisableDNS). Key retrieval (never print): ./paas tg apps/contabo output -json litellm_master_key.
- systemd StartLimitIntervalSec=0 AND StartLimitBurst=0 (NixOS eval requires both) disables rate limiting, so the unit retries every 10s until litellm exists (bootstrap window).
- Node has no swap; agent memory caps only exist when t3's agent scopes are on (needs the user manager = linger). Post-deploy check the log line "Agent scopes are on".
- Wrapper PATH must include /run/wrappers/bin (sudo) and the HM per-user bin.
- Deploy: `PLATFORM_DIR=<tree> ./secrets/paas tg network/contabo plan|apply`. The plan touches only module.deploy resources (terraform_data replacements + local_sensitive_file re-creation); nixos-rebuild builds and switches on the node. `make -C secrets tg` does NOT exist in the actual wrapper Makefile despite AGENTS.md/skeleton documenting it — use ./secrets/paas tg.
- t3 re-fetches its model manifest from upstream main hourly: slugs/minVersions can drift without a t3 version bump.

In the code: nixos/t3code.nix, flake.nix deployContabo list; tf-modules-services/litellm/main.tf:13-16 (master key); nixos-darwin/claude-code.nix:45-49 (model env names).
- admin_services entries must keep a uniform object type: mixing {service,namespace} and {host} entries unifies to map(map(string)) and changes port/bool types for the five existing services. Solved by normalizing both maps to {host, port, groups} in locals.
- Apply order: commit + push plateforme, bump the wrapper pin, add enable_t3_worker = true to the wrapper paas/contabo env.hcl, then network/contabo apply (bind change), then paas/contabo apply (service, DNS record, cert SAN).
- Link: linkedEnvironmentsEnabled must be true on both servers (settings JSON only, no CLI flag), pairing needs protocol 2, then `t3 pair` on the node and `t3 environment link https://t3.mesh.<domain>` on the Mac. The link path through the proxy is not live-tested.
- 7/7 plan tests pass in a /tmp/paas-tf-root scratch copy; the five existing service bodies are byte-identical after normalization, so the paas apply should show no change to them.

In the code: tf-root-paas/main.tf (cluster_admin_services, node_admin_services, admin_services, restful_resource.admin_service, netbird_dns_record.node), variables enable_t3_worker + node_pod_ip, paas.tftest.hcl run t3_worker_is_ops_only_behind_the_proxy, nixos/t3code.nix t3Start, docs/5-mesh-access.md.
- `make bootstrap` from plateforme passes PLATFORM_DIR=$(CURDIR) automatically (working tree); `./secrets/paas tg` does NOT. A detached apply without PLATFORM_DIR silently builds the wrapper's locked pin and changes nothing on the node.
- Detached apply that survives session/app teardown: `nohup perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' -- /bin/bash -c 'PLATFORM_DIR=$PWD exec caffeinate -i ./secrets/paas tg network/contabo apply -auto-approve'`. Plain Bash background tasks were killed mid-switch twice.
- Post-switch verification: `readlink -f /run/current-system`, `loginctl show-user admin -p Linger`, `systemctl --user is-active t3code`, `journalctl --user -u t3code -n 25`, then `curl http://10.42.1.0:3773/.well-known/t3/environment` from the node and `curl https://t3.mesh.<domain>/.well-known/t3/environment` from the Mac (200 with the descriptor JSON = the whole NetBird-proxy path works).
- Phone pairing: the `t3.mesh` service is ops-prod only, so the phone peer must be in netbird_ops_peers in the wrapper env.hcl (hand-added peers get reverted by apply). `t3 pair` on the node prints a pair URL with the node's internal origin — replace it with https://t3.mesh.<domain>/pair#token=<code>.

In the code: nixos/t3code.nix (unstablePkgs, t3code-cli, T3CODE_LOG_LEVEL=Info), nixos-darwin/t3code.nix (same CLI package), secrets/Makefile PLATFORM_DIR semantics.
