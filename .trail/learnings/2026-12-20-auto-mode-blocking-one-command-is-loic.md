---
title: "Auto mode blocking one command is fixed by a Claude Code allow rule, not by gateway config"
author: Loic-roux-404
date: 2026-12-20
branch: main
cost: { minutes: 1, tokens: 0 }
id: l-c20b44bc
scope: repo
status: active
src: agent
touches:
  - nixos-darwin/claude-code.nix
---

## Decided
When auto mode keeps blocking one known command, allow it with a narrow rule in `permissions.allow` in `nixos-darwin/claude-code.nix`. Allow rules resolve before the auto-mode classifier runs, so the command never reaches it. First use: `Bash(wmill sync push --yes)` (2026-12-20).

## Tried and ruled out
- Fixing it in the litellm gateway. The auto-mode classifier is Claude Code's own prompt, sent to `CLAUDE_CODE_AUTO_MODE_MODEL` (the flash model) through the gateway, with `CLAUDE_CODE_AUTO_MODE_SERVER = "0"`. The gateway only carries that model call; it has no allowlist for classifier verdicts.
- `autoMode.allow`: prose exceptions that the classifier model reads, so the flash model still decides on every run. `~/.claude/settings.json` is home-manager-owned, so that entry would live in the same Nix file anyway.
- Prefix rule `Bash(wmill sync push:*)`: it would also auto-approve `--base-url`, `--token` and `--plain-secrets`, which can push secrets to an arbitrary instance with no review.

## Watch out
- The rule takes effect only after `make bootstrap` and a Claude Code restart: settings load at session start.
- The exact rule covers only that command text. Any extra flag (for example `--skip-schema`) still goes to the classifier.

## In the code:
- `nixos-darwin/claude-code.nix`, `permissions.allow`
