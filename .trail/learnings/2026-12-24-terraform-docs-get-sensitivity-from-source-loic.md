---
title: Terraform docs get sensitivity from source and edges from every module
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 38, tokens: 1167652 }
id: l-8dd5c6d7
scope: repo
status: active
src: agent
touches:
  - ".agent/scratchpad.md"
  - docs/9-ai-environment.md
  - mkdocs.yml
  - docs/index.md
  - docs/5-mesh-access.md
  - scripts/generate-terraform-modules-docs.py
  - docs/1-install.md
  - docs/3-skeleton.md
  - docs/4-distribution.md
  - AGENTS.md
---

## Decided
- Generate the Terraform module reference from terraform-docs 0.22.0 JSON for descriptions, types and defaults, but read literal `sensitive = true` from source `variable` blocks because the JSON output omits sensitivity. The generator fails if source and tool input names or module calls do not match exactly.
- Render Mermaid arrows for every local `module` source reference, including leaf modules, not only composition roots. Current tree has 22 root edges plus listmonk/windmill/n8n nested Postgres/Valkey edges.
- Gate the committed reference with a deterministic `--check`; placeholders are actual empty or zero-byte Terraform directories. The documented former pinniped/minio directories do not exist in this checkout.
- Gate automatic access with `paas.aiStack.t3NodeDomain`. In nix-darwin's hardcoded `userLaunchd` activation slot, extend or establish the NetBird session, then let `postActivation` run home-manager and link the T3 worker with `approval-required` access.
- Store a one-time `t3_pairing_code` in Darwin SOPS. Bootstrap reuses an existing mesh link and consumes a code only when the link is missing; it never calls SSH.
- T3 has no unauthenticated remote pairing-code API. Only a full-scope peer can mint one, so initial provisioning still needs `t3 auth pairing create` on the worker or an equivalent authorized client.

## Tried and ruled out
- Trusting terraform-docs JSON alone for sensitive flags: it reports no sensitivity, losing 41 marked inputs.
- Showing only root-to-leaf edges: hides four real service-to-database dependencies, so the picture is not the module architecture.
- Treating the local browser's blank Mermaid containers as a syntax failure: the existing index diagram is also blank, while real Mermaid 9.3.0 `parse()` accepts both new diagrams and MkDocs builds successfully.
- Custom nix-darwin activation names and `after`/`deps`: this pinned version silently ignores custom names and rejects those ordering fields. Duplicating `postActivation` is invalid; prepending there also changes Pebble ordering.
- A long-lived full-scope API token instead of the one-time code: strictly broader access with no benefit after pairing.
- T3 Connect for bootstrap: bypasses the ops-only NetBird front on the root-equivalent worker.

## Watch out
- The pre-existing site integration leaves `.mermaid` containers empty in a locally built site; the new diagrams parse but visual rendering needs separate investigation. Strict MkDocs also still fails on three older missing-link warnings.
- After adding the generator stage it so trail sees the source symbols; a STALE graph resolves with `trail build` then `trail check`.

In the code:
- `scripts/generate-terraform-modules-docs.py`: `load_module`, `render_architecture`, `source_variables`; run `nix shell nixpkgs#terraform-docs nixpkgs#python3 -c python3 scripts/generate-terraform-modules-docs.py --check`.
- Verified coverage: `29 leaf modules, 3 roots, 3 placeholders, 291 inputs, 26 source edges`; 41 sensitive inputs.
- Local site warning files: `docs/1-install.md`, `docs/3-skeleton.md`, `docs/4-distribution.md`.
- The wrapper now sets the production domain. Add the code to `darwin.yaml` before the next bootstrap; missing codes stop activation with a clear error. Expired SSO still needs the browser.
- Default configuration keeps everything off. Home DAG script text is `.data`; system activation text is `.text`.

- `nixos-darwin/configuration.nix`, `nixos-darwin/t3code.nix`, `nixos-options/default.nix`.
- Mint: `t3 auth pairing create --ttl 30d --label desktop-bootstrap --json`.
- Fake-CLI tests cover existing-link skip, missing-code failure, successful link, session extension and expired-session login; no real pairing ran.
