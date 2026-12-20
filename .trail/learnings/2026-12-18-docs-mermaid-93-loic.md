---
title: "Docs diagrams must stay Mermaid 9.3 compatible"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-2c646c1f
scope: repo
status: active
src: agent
touches:
  - mkdocs.yml
  - docs/index.md
  - docs/stylesheets/extra.css
---

## Decided

- Docs diagrams stay Mermaid 9.3-compatible: `mkdocs-material==9.0.6` has no bundled Mermaid and loads `mermaid@9.3.0` from unpkg in the browser (`pymdownx.superfences` custom fence in `mkdocs.yml`).

## Watch out

- No `~~~` invisible links, no `architecture-beta`/`block-beta`, no reverse arrows (`a <== b`) — all newer than 9.3.
- The architecture diagram in `docs/index.md` (converted from the StarUML source `docs/images/archi.mdj`) uses rank hints written as plain `---` links hidden by `linkStyle <edge index> stroke:transparent` — renumber that index whenever an edge is added or removed.
- The page sets `hide: toc` and `docs/stylesheets/extra.css` drops the empty toc sidebar that 9.0.6 would otherwise keep (242px), so the diagram gets the full content width.

In the code: `mkdocs.yml` (custom fence), `docs/index.md` (diagram + linkStyle), `docs/stylesheets/extra.css`.