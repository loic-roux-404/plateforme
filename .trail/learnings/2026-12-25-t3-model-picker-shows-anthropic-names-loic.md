---
title: T3 model picker shows Anthropic names until litellm customModels are declared; the gateway endpoint was already correct
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 53, tokens: 701757 }
id: l-d7c62e4c
scope: repo
status: active
src: agent
touches:
  - ".github/workflows/terraform-apply.yml"
  - docs/12-state-cd.md
  - AGENTS.md
  - docs/4-distribution.md
  - mkdocs.yml
  - skeleton/.gitignore
  - skeleton/paas
  - skeleton/terragrunt/apps/contabo/env.hcl
  - skeleton/terragrunt/apps/local/env.hcl
  - skeleton/terragrunt/cloud/state/env.hcl
---

## Decided
The node T3 worker showing "Anthropic" was the **model picker**, not the endpoint/auth. T3 (0.1.6) builds the picker from its bundled Anthropic catalog plus `providerInstances.<instanceId>.config.customModels`; it ignores gateway-discovered models. Fix: declare the litellm ids as code — `programs.t3code.userSettings.providerInstances.claudeAgent.config.customModels = [ "auto" <flash> ]` (instance id is `claudeAgent`, `CustomModelSetting = string | entry`). Ids shared from `nixpkgs/claude-code-settings.nix` `models`.

## Tried and ruled out
- `CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY`: claude does fetch gateway `/v1/models` with it, but the 0.1.6 picker never reads the discovered models — only bundled catalog + customModels. Not the fix.
- Chasing the endpoint/auth: already correct. Node unit env (`t3Start` evals `t3code-gateway-env` -> `ANTHROPIC_BASE_URL=https://litellm.mesh.<domain>` + master key); Mac `~/.claude/settings.json` -> rtk-proxy. T3's provider probe falls back to `process.env.ANTHROPIC_BASE_URL`, and `systemd-run --user --scope` preserves the caller env, so claude already used litellm.

## Watch out
- Reading a live prod process env (`/proc/<pid>/environ`) is blocked by the auto-mode classifier unless the user names the node and approves. Diagnose from the nix config + the bundled T3 dist in the local nix store instead.
- Node t3 was 0.1.6 (old pin) while the Mac/current pin is 0.1.17; a network-layer redeploy bumps it. customModels works on both.
- In the code: `nixos/t3code.nix`, `nixos-darwin/t3code.nix` (customModels + reconnect daemons), `nixpkgs/claude-code-settings.nix` (`models`), `tf-root-paas` `t3_mesh_wide` (t3 proxy ops->All).
