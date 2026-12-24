---
title: T3 Code shares Claude settings and uses the mesh-hosted LiteLLM gateway
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 13, tokens: 233515 }
id: l-cbb67428
scope: repo
status: active
replaces: l-2082da9e
src: agent
touches:
  - ".agent/scratchpad.md"
  - nixpkgs/claude-code-settings.nix
  - nixos/t3code.nix
  - nixos/deploy.nix
  - tf-root-paas/main.tf
  - nixos-darwin/claude-code.nix
  - tf-root-paas/paas.tftest.hcl
  - docs/5-mesh-access.md
  - docs/6-nix-options.md
  - AGENTS.md
---

## Decided
- The NixOS T3 worker and its direct Claude CLI use `https://litellm.mesh.<paasDomain>` with the LiteLLM master key from Kubernetes secret `litellm-env`. The node is a permanent mesh peer, so a stable mesh URL replaces the ClusterIP lookup.
- NetBird DNS management is enabled on the node so the mesh hostname resolves. LiteLLM uses NetBird's built-in `All` group because the node peer is not in `ops`/`ci`; the master key remains mandatory.
- Shared Claude model aliases, environment and deny permissions live in `nixpkgs/claude-code-settings.nix`. macOS adds its local rtk-proxy URL, apiKeyHelper and UI integrations; the node injects the mesh URL and token only at runtime.
- Unchanged T3 design: Nix owns the serve lifecycle, Claude is the only provider, the server binds flannel.1 behind the ops-only NetBird reverse proxy, and linked environments remain enabled on both peers.

## Tried and ruled out
- ClusterIP discovery plus a second copy of the Claude settings: duplicated model tiers drifted, and Service recreation changed the endpoint. The user directed mesh reuse because the node is always connected.
- Importing the entire Darwin Claude module on NixOS: that would pull Darwin-only mutable settings, rtk-proxy wiring, plugins, MCP and LSP configuration onto the worker. Share only the common settings.
- Keeping LiteLLM restricted to `ops`/`ci`: the node peer is only in `All`, and hand-added group membership is reverted by Terraform.

## Watch out
- This replaces the earlier ClusterIP-only decision. The paas-layer `All` gate and node NetBird DNS must both be active before the worker can reach the gateway; the service keeps retrying during bootstrap.
- Master-key rotation still requires `systemctl --user restart t3code`. Never print the exports produced by `t3code-gateway-env`.

In the code: `nixpkgs/claude-code-settings.nix`, `nixos-darwin/claude-code.nix`, `nixos/t3code.nix`, `nixos/deploy.nix`, `tf-root-paas/main.tf`, `tf-root-paas/paas.tftest.hcl`, `docs/5-mesh-access.md`, `docs/6-nix-options.md`.
