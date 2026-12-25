---
title: Post-deploy pairing and generated docs avoid bootstrap coupling
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 19, tokens: 852899 }
id: l-8892ebf6
scope: repo
status: active
replaces: l-8dd5c6d7
src: agent
touches:
  - ".agent/scratchpad.md"
  - skeleton/paas
  - nixos-options/default.nix
  - nixos-darwin/configuration.nix
  - nixos-darwin/t3code.nix
  - skeleton/flake.nix
  - docs/6-nix-options.md
  - nixos/t3-pairing-ui.py
  - nixos/t3code.nix
  - tf-root-paas/main.tf
---

## Decided
- Keep the Terraform module reference generated from `terraform-docs` JSON plus source `sensitive = true` and every local module edge. The deterministic `--check` remains the coverage gate (29 leaves, 3 roots, 291 inputs, 26 edges).
- Keep `make bootstrap` local. Optional `paas.aiStack.netbirdAutoLogin` handles only the desktop NetBird session; it never reads cloud state or pairs T3.
- Pair desktops with `paas t3 pair`: read applied cloud/paas state, mint a one-time code via SSH, link local T3 with `approval-required`, and skip an existing mesh URL. No Terraform apply or Nix pairing secret is involved.
- For phones, the node runs a tiny page at `/pairing/` on the existing ops-only `t3.mesh` service. It calls local `t3 auth pairing create` and returns a five-minute `credential`/`pairUrl`; no new hostname or certificate SAN is needed.

## Tried and ruled out
- Nix activation pairing with a SOPS code: it makes local bootstrap depend on a cloud-deployed node, a cycle. The pairing secret and activation link were removed.
- A public/unauthenticated pairing-code API or T3 Connect: bypasses the ops-only NetBird gate. Only an already authorized full-scope client can mint remotely.
- `NoNewPrivileges` on the UI service: it blocks the `sudo` read of `paasDomain`, so it is not used there.

## Watch out
- Apply `network/contabo` for the UI service and `paas/contabo` for the second proxy target before using `/pairing/`. The CLI is explicitly post-deploy.
- The UI binds flannel.1, not public/mesh interfaces; NetBird identity is the gate. Tokens are never logged.
- Tests: Terraform 7/7, UI 4/4, fake-state CLI link/skip, full node eval and MkDocs build. No real bootstrap, pairing or apply ran.

In the code:
- `skeleton/paas`, `nixos/t3-pairing-ui.py`, `nixos/t3code.nix`, `tf-root-paas/main.tf`, `docs/9-ai-environment.md`.
- `scripts/generate-terraform-modules-docs.py --check` remains deterministic.
