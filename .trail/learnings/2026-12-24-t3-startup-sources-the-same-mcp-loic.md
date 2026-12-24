---
title: T3 startup sources the same MCP env files on Darwin and NixOS
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 10, tokens: 38236 }
id: l-00edc9ec
scope: repo
status: active
replaces: l-6ccea79f
src: agent
touches:
  - ".agent/scratchpad.md"
  - nixos/t3code.nix
  - nixpkgs/claude-code-settings.nix
  - nixos-darwin/t3code.nix
  - nixos-darwin/home-manager.nix
  - nixos/deploy.nix
---

## Decided
- The NixOS T3 start wrapper sources `gh-token.env`, `parallel-api-key.env` and `context7-api-key.env` from `/home/<user>/.config/sops-nix/`, matching Darwin. Each file is optional; values enter the T3 process environment and are inherited by Claude and MCP children.
- Sourcing happens before the mesh gateway setup and `t3 serve`. Missing files are skipped and no values are printed.
- The rest of the full shared Claude configuration remains in `nixpkgs/claude-code-settings.nix`; rtk stays Darwin-only.

## Tried and ruled out
- Leaving MCP credentials only in declarative MCP arguments: secrets must never enter the Nix store or process list. The existing `mcp-remote` `${PARALLEL_API_KEY}` expansion now receives the sourced value.
- Declaring new NixOS SOPS secrets without verifying the wrapper contains those keys: that could break the next deploy. This change only mirrors the requested startup sourcing.

## Watch out
- NixOS currently does not render these env files. They take effect only when provisioned at the same paths; missing files remain a no-op.
- Restart `t3code` after changing an env file so the user service reloads it.

In the code: `nixos/t3code.nix` (`t3Start`), `nixos-darwin/t3code.nix` (matching loop), `nixos-darwin/home-manager.nix` (Darwin templates), `nixpkgs/claude-code-settings.nix` (MCP definitions).
