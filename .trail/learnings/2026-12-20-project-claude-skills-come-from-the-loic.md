---
title: "Project Claude skills come from the flake dev shell, not a host rebuild"
author: Loic-roux-404
date: 2026-12-20
branch: main
cost: { minutes: 16, tokens: 118130 }
id: l-265a8722
scope: repo
status: active
src: agent
touches:
  - flake.nix
  - nixos-darwin/claude-code.nix
---

## Decided
The four functional TypeScript/React skills (core-typescript, architecture-and-design,
react, implementation-functional-patterns) reach this repo through direnv: `use flake`
in .envrc, and the dev shell's shellHook symlinks pinned store directories into
.claude/skills/. Claude Code has no environment variable for an extra skills directory,
so a symlink into .claude/skills is the only project-scoped hook.

The same four skills are also declared globally in the personal nix-darwin config
(programs.claude-code.skills). Personal skills override project skills of the same name,
so the two must stay on the same pins or the global ones silently win.

## Tried and ruled out
An env var pointing Claude Code at a custom skills folder — none exists. Only
--add-dir / permissions.additionalDirectories add a directory, and those are per-session.

## Watch out
The symlinks are gitignored by exact name. Adding a fifth skill means adding its
.gitignore line too, or it shows up as an untracked store symlink.

In the code: flake.nix (inputs frontend-skills/dot-skills, `skills` attrset, shellHook),
.envrc, .gitignore. Global counterpart: nixos-darwin/claude-code.nix in the personal
nix config repo.
