---
title: Terraform docs get sensitivity from source and edges from every module
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 20, tokens: 1030843 }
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
---

## Decided
- Generate the Terraform module reference from terraform-docs 0.22.0 JSON for descriptions, types and defaults, but read literal `sensitive = true` from source `variable` blocks because the JSON output omits sensitivity. The generator fails if source and tool input names or module calls do not match exactly.
- Render Mermaid arrows for every local `module` source reference, including leaf modules, not only composition roots. Current tree has 22 root edges plus listmonk/windmill/n8n nested Postgres/Valkey edges.
- Gate the committed reference with a deterministic `--check`; placeholders are actual empty or zero-byte Terraform directories. The documented former pinniped/minio directories do not exist in this checkout.

## Tried and ruled out
- Trusting terraform-docs JSON alone for sensitive flags: it reports no sensitivity, losing 41 marked inputs.
- Showing only root-to-leaf edges: hides four real service-to-database dependencies, so the picture is not the module architecture.
- Treating the local browser's blank Mermaid containers as a syntax failure: the existing index diagram is also blank, while real Mermaid 9.3.0 `parse()` accepts both new diagrams and MkDocs builds successfully.

## Watch out
- The pre-existing site integration leaves `.mermaid` containers empty in a locally built site; the new diagrams parse but visual rendering needs separate investigation. Strict MkDocs also still fails on three older missing-link warnings.
- After adding the generator stage it so trail sees the source symbols; a STALE graph resolves with `trail build` then `trail check`.

In the code:
- `scripts/generate-terraform-modules-docs.py`: `load_module`, `render_architecture`, `source_variables`; run `nix shell nixpkgs#terraform-docs nixpkgs#python3 -c python3 scripts/generate-terraform-modules-docs.py --check`.
- Verified coverage: `29 leaf modules, 3 roots, 3 placeholders, 291 inputs, 26 source edges`; 41 sensitive inputs.
- Local site warning files: `docs/1-install.md`, `docs/3-skeleton.md`, `docs/4-distribution.md`.
