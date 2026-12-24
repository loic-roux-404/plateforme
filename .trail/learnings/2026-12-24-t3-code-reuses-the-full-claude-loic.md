---
title: T3 Code reuses the full Claude configuration except credentials and rtk
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 15, tokens: 94386 }
id: l-6ccea79f
scope: repo
status: active
replaces: l-cbb67428
src: agent
touches:
  - ".agent/scratchpad.md"
  - nixpkgs/claude-code-settings.nix
  - nixos-darwin/claude-code.nix
  - nixos/t3code.nix
  - flake.nix
  - nixos-darwin/home-manager.nix
---

## Decided
- `nixpkgs/claude-code-settings.nix` exports shared tool packages and Claude program options: model settings, deny permissions, enabled plugins, MCP servers, language servers, marketplaces, skills and global context.
- macOS adds only its local rtk-proxy URL, apiKeyHelper, mutable settings, allow rules and rtk hook. The NixOS T3 worker imports the shared programs and packages without rtk.
- NixOS receives flake `inputs` through `specialArgs` so marketplace and skill store paths come from the same lockfile. The mesh-hosted LiteLLM URL and Kubernetes master-key lookup remain unchanged.
- Darwin appends the shared tool packages outside the `paas.aiStack.enable` gate, preserving editor LSPs and Node.js when an example wrapper disables AI providers.

## Tried and ruled out
- Copying the remaining Claude sections into the node module: the user requested reuse because duplicated definitions drift.
- Moving the shared packages under the Darwin AI-stack gate: that would remove general editor tools when the AI providers are disabled.
- Sharing rtk with the node: explicitly deferred; only the global-context phrase `rtk when available` remains.

## Watch out
- MCP configuration contains no credentials. `parallel-search` needs `PARALLEL_API_KEY` in the Claude process environment; node secret provisioning was not added. Chrome DevTools also needs a usable browser runtime.
- The evaluated node configuration must not contain `settings.hooks` or `ANTHROPIC_BASE_URL`; the T3 start wrapper supplies the mesh URL and token.

In the code: `nixpkgs/claude-code-settings.nix`, `nixos-darwin/claude-code.nix`, `nixos-darwin/home-manager.nix`, `nixos/t3code.nix`, `flake.nix`.
