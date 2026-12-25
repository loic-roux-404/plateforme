---
title: Bootstrap performs no network login or device pairing
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 7, tokens: 500390 }
id: l-4c755179
scope: repo
status: active
replaces: l-8892ebf6
src: agent
touches:
  - skeleton/paas
  - tests/paas-t3-pair.sh
  - docs/9-ai-environment.md
  - ".agent/scratchpad.md"
  - nixos-darwin/configuration.nix
  - nixos-options/default.nix
  - skeleton/flake.nix
  - docs/6-nix-options.md
  - AGENTS.md
  - nixos/t3-pairing-ui.py
---

## Decided
- `make bootstrap` does not log into NetBird or pair T3 devices. The NetBird daemon remains declared; login is explicit in `make login` or `paas t3 pair`.
- `paas t3 pair` checks the mesh, runs `sudo netbird up --disable-auto-connect=false` when needed, reads applied state, mints a one-time code via SSH and links local T3 with `approval-required`. Existing mesh URLs are skipped; credentials are never printed.
- Phones use `/pairing/` on the existing ops-only `t3.mesh` service. The node-local page calls `t3 auth pairing create` and returns a five-minute credential/pairUrl without logging it. No new hostname or SAN is needed.
- The Terraform module reference stays generated from terraform-docs JSON plus source `sensitive = true`, covering every local module edge and gated by deterministic `--check`.

## Tried and ruled out
- Bootstrap NetBird auto-login and a SOPS T3 pairing code: both put remote/cloud lifecycle into local bootstrap. The option, secret and activation logic were removed.
- Public/unauthenticated pairing APIs or T3 Connect: bypass the ops-only NetBird gate.

## Watch out
- Apply network/contabo for the UI service and paas/contabo for its proxy target before using `/pairing/`.
- Tests: Terraform 7/7, UI 4/4, CLI link/skip/NetBird recovery, default and wrapper evals, MkDocs build. No real bootstrap, pairing or apply ran.

In the code:
- `nixos-darwin/configuration.nix`, `nixos-options/default.nix`, `skeleton/paas`, `nixos/t3-pairing-ui.py`, `tf-root-paas/main.tf`.
- `netbirdAutoLogin`, `t3NodeDomain` and `t3_pairing_code` no longer exist in active configuration.
