---
title: LiteLLM provider order list is both priority and enablement; all fallback chains are generated from it
author: Loic-roux-404
date: 2026-12-23
branch: main
cost: { minutes: 16, tokens: 133913 }
id: l-fb60e31f
scope: repo
status: active
src: agent
touches:
  - nixpkgs/litellm-gateway.nix
  - nixos-options/default.nix
  - nixos-darwin/litellm.nix
  - docs/6-nix-options.md
  - secrets/flake.nix
  - flake.nix
  - nix-lib/mkDarwinSystem.nix
---

## Decided
`paas.aiStack.providerOrder` (darwin option, default `[ "alibaba" "opencode" "zai" ]`) drives the whole litellm gateway routing: first provider serves every `auto` complexity tier, the rest back it in list order. Membership is enablement — an absent provider's models, aliases and fallback edges are filtered out and its sops key is no longer declared (cancelled subscription can drop its key from darwin.yaml; re-add to restore). The hand-written fallbackPairs list is deleted: ALL fallback chains are generated from capability families (flash / glm-5.4 / frontier), one model per provider, walked in providerOrder. Operator rotates the list in the wrapper flake on weekly quota resets, then `make bootstrap`.

## Tried and ruled out
- Keeping static fallbackPairs and only overriding auto-tier heads: left non-auto groups on a fixed provider order, contradicting the rotation goal.
- Per-tier fallback chains keyed only by tier head: GLM-5.4 covers MEDIUM and COMPLEX on zai, so two chains collide on one key. Resolution: higher tier wins (a failed COMPLEX call falls back within its class).
- oss_classifier without opencode: the jev classifier rides the OpenCode key/endpoint. With opencode filtered out, `classifier_type: heuristic` classifies locally (no API call).

## Watch out
- Zen plain `glm-5.4` had NO model group before (only `glm-5.4[1m]`); opencode-first MEDIUM would target an unserved model. Added to zenModels.
- Default-order behavior changed: auto REASONING is now the first provider's COMPLEX model (was hardcoded kimi-k3.1-pro). Cluster image keeps the default order.
- gpt-6-luna (Supabase Studio) stays kimi-on-Zen while opencode is enabled; with opencode filtered it copies the first enabled provider's COMPLEX entry so Studio keeps working.
- Wrapper `modules` override REPLACES the variant module list — re-include `plateforme.lib.attrValues plateforme.darwinModules` (extraModules stays per-variant).

In the code: nixpkgs/litellm-gateway.nix (providerOrder param + assert, autoTierModels families, familyChains/aliasFallbacks, providerEntries filtering), nixos-options/default.nix (aiStack.providerOrder), nixos-darwin/litellm.nix (conditional sops secrets + key exports), secrets/flake.nix (operator order, currently zai-first), docs/6-nix-options.md. Tests: /tmp/litellm-order-test.py pattern — build passthru.config per order via impure getFlake, yq to JSON, assert served-model sets, tier heads, chain order, classifier type, and rejection of empty/duplicate/unknown orders.
