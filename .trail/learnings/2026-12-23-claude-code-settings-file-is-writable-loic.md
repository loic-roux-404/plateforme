---
title: "Claude Code settings file is writable via home-manager mutableSettings, not chmod"
author: Loic-roux-404
date: 2026-12-23
branch: main
cost: { minutes: 2, tokens: 31501 }
id: l-1a3dff0e
scope: repo
status: active
src: agent
touches:
  - nixos-darwin/claude-code.nix
---

## Decided
`programs.claude-code.mutableSettings = true` in nixos-darwin/claude-code.nix. The locked home-manager module already ships this option: activation jq-merges declared settings into a writable ~/.claude/settings.json (mode 600) instead of a read-only store symlink. Fixes the /model picker error `EACCES: permission denied, open '/nix/store/...-home-manager-files/.claude/settings.json'`.

## Tried and ruled out
Custom activation copy/chmod of the store symlink — unnecessary, upstream option exists. chmod on the store path — impossible, store is immutable.

## Watch out
Declared keys (including `model = "opusplan"`) overwrite the file on every `make bootstrap`; a model picked in the UI survives only until the next rebuild. To make picker choice permanent, remove `model` from the declared settings. Removing a declaration never removes the key from the mutable file. Switching back to immutable requires deleting the writable file first.

In the code: nixos-darwin/claude-code.nix `mutableSettings = true;`; upstream merge logic in home-manager modules/programs/claude-code/default.nix (`claudeCodeSettings` activation, `mkImpureConfigMerger`).
