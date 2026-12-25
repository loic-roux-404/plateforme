---
title: T3 pairing UI is a packaged Flask app; its tests run in the nix checkPhase
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 57, tokens: 703543 }
id: l-c74a42f2
scope: repo
status: active
src: agent
touches:
  - nixpkgs/t3-pairing-ui/app.py
  - nixpkgs/t3-pairing-ui/static/index.html
  - nixpkgs/t3-pairing-ui/static/style.css
  - nixpkgs/t3-pairing-ui/static/app.js
  - nixpkgs/t3-pairing-ui/test_app.py
  - nixpkgs/t3-pairing-ui.nix
  - nixos/t3code.nix
  - flake.nix
  - ".agent/scratchpad.md"
  - flake.lock
---

## Decided
- The pairing page is a real package: sources in nixpkgs/t3-pairing-ui/ (app.py + static/index.html, style.css, app.js), wrapped by nixpkgs/t3-pairing-ui.nix with flask + waitress from python3.withPackages. nixos/t3code.nix callPackages it and execs bin/t3-pairing-ui; the flake exposes packages.t3-pairing-ui so `nix build .#t3-pairing-ui` builds it AND runs its unit tests in checkPhase.
- waitress serves the app (production WSGI, warning-level logging only) so no request URLs, bodies or pairing credentials ever reach logs; the old http.server handler class is gone.
- Splitting HTML/CSS/JS into local static files let the CSP drop 'unsafe-inline' (default-src 'self'); relative URLs keep the page working under the proxy's /pairing/ prefix.
- `t3-pairing-ui.service` runs with NO namespace sandboxing (PrivateTmp removed): it must `sudo cat /run/secrets/paasDomain`, like t3code's gateway env. A comment in nixos/t3code.nix records why.
- Prod deploy of uncommitted work without shipping unrelated WIP: detached worktree at HEAD + `git apply --index` of `git diff --cached --binary`, then `PLATFORM_DIR=<worktree>` for `paas tg`; removed after the applies (verified the tree's staged diff equals the main repo's first).
- `programs.t3code.mutableUserSettings` stays `true` on BOTH the Mac (nixos-darwin/t3code.nix) and the node (nixos/t3code.nix). HM's merger writes a real 600 file and re-applies declarative keys each activation (`$dynamic * $static`), so `linkedEnvironmentsEnabled` and the playwright MCP entry stay enforced while t3 keeps runtime keys.
- Runtime unblock without a system rebuild: replace the settings symlink with an identical regular 600 file, then restart the agent/unit. The declarative fix still needs `make bootstrap` (Mac) / a network apply (node).

## Tried and ruled out
- FastAPI: pydantic-core drags a Rust build into the closure — same uncached-closure trap as the t3code Electron build on the 12 GB prod node. Flask + waitress are pure Python and fully cached.
- Keeping the test under tests/: it would need flask on PATH; inside the package, checkPhase provides the wrapped interpreter for free.
- Keeping PrivateTmp: on prod the unit restart-looped with "sudo: /nix/store/...-sudo-1.9.17p2/bin/sudo must be owned by uid 0 and have the setuid bit set". Reproduced in transient user units on the node: PrivateTmp + `sudo` fails; same command without PrivateTmp returns 0; explicit `/run/wrappers/bin/sudo` under PrivateTmp fails too, so it is not a PATH fall-through.
- Deploying from the real working tree: it would have shipped unstaged WIP (nixpkgs-unstable bump in flake.lock, claude-code-settings, litellm-gateway).
- Reading the error as a missing Labs flag: settings.json already had `linkedEnvironmentsEnabled: true` on both machines. The flag read false because the settings SERVICE failed, not because the key was absent (`orElseSucceed(() => false)` in the CLI bundle).
- Keeping `mutableUserSettings = false` for "declarative, no runtime merge": t3 writes settings atomically via mkdtemp beside the RESOLVED target, so a store symlink makes it fail — EACCES on the Mac (t3 serve dies at startup, launchd ran it 9422 times, nothing on :3773), EROFS on the node (server stays up, settings service degraded).

## Watch out
- The mint endpoint keeps the argv-list subprocess (no shell), the label allowlist, the X-Requested-With CSRF gate, and now also requires pairUrl to be https.

In the code: nixpkgs/t3-pairing-ui.nix, nixpkgs/t3-pairing-ui/{app.py,test_app.py,static/}, nixos/t3code.nix (t3PairingUi), flake.nix (packages.t3-pairing-ui).
- `PrivateTmp=yes` on a `systemd --user` unit puts it in a user namespace where root is unmapped, so root-owned setuid files cannot elevate (mechanism inferred, not confirmed on the node). Same family as NoNewPrivileges, already ruled out for this unit earlier. Any user unit that calls sudo is affected.
- Pre-flight that proves deploy scope: `nixos-rebuild build --build-host <node>` (no switch), then `nix store diff-closures /run/current-system <new-system>` on the node. nixos-rebuild (ng) has no `--out-link`; the result symlink lands in the cwd.
- After deploying from a temporary PLATFORM_DIR, network state's `nix_flake_reset` points at that path until the next network apply from the normal tree; a destroy before then skips reset-to-initial (`on_failure = continue`).
- Prod on 2026-12-25: pairing page live at https://t3.mesh.404-tools.xyz/pairing/ (mint exercised, credential never printed); the CI NetBird setup key had expired and was rotated + pushed to 3 repos; litellm access groups moved ops+ci -> All (committed config catching up).

In the code: nixos/t3code.nix (t3-pairing-ui unit comment), tf-modules-nix/deploy/main.tf (switch/reboot fallback), skeleton/paas (PLATFORM_DIR contract).
- Symptom chain: `paas t3 pair` -> "Linked environments is off on this machine. Turn it on in Settings -> Labs." Check `~/Library/Logs/T3Code/stdout` for `ServerSettingsError: Server settings write-file failed` and `launchctl print gui/$UID/org.nix-community.home.t3code` (runs counter, last exit code) before touching the flag.
- HM's `mkImpureConfigMerger` REFUSES to replace a symlink resolving into /nix/store; `linkGeneration` must drop the old `home.file` entry first (it does when the key becomes mutable). Verify the file is regular after the switch.
- The running server keeps its failed settings state in memory: after the file becomes writable, restart t3code (node) / kickstart the agent (Mac) or the flag still reads false.
- Verified 2026-12-25: `paas t3 pair contabo` links contabo-master-0 with approval-required access, status reachable, urls https://t3.mesh.404-tools.xyz, link expires 2027-01-24.

In the code: nixos-darwin/t3code.nix, nixos/t3code.nix (mutableUserSettings + comments), HM modules/programs/t3code.nix (merger vs store symlink).
