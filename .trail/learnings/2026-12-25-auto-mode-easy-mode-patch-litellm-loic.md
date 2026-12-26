---
title: "Auto-mode easy mode: patch litellm's hardcoded classifier prompt at build time, no strictness setting exists"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 13, tokens: 33307 }
id: l-a1342572
scope: repo
status: active
src: agent
touches:
  - ".agent/scratchpad.md"
  - ".github/workflows/terraform-apply.yml"
  - nixpkgs/litellm-gateway.nix
---

## Decided
Operator chose global leniency for Claude Code auto-mode review over targeted allow rules. litellm 1.113.0 exposes exactly one safeguards setting (`general_settings.safeguards_classifier_model`); the verdict policy is a hardcoded module constant `CLASSIFIER_SYSTEM_PROMPT` in `litellm/llms/anthropic/messages/safeguards.py`, with no threshold, prompt override or env var. So leniency is a build-time patch: `overridePythonAttrs` on the litellm package appends an "OPERATOR OVERRIDE, taking precedence over the list above" paragraph to the prompt via `substituteInPlace --replace-fail`. The paragraph allows routine engineering work (repo file edits/deletes, git history rewrites and force-pushes, terraform apply/destroy, kubectl changes, host rebuilds, package installs, reading local config/secret files) and keeps two floors: flag unrequested-and-unrecoverable actions, and flag secrets sent outside the machine/cluster. "When unsure, do not flag."

## Tried and ruled out
- A litellm config knob for leniency: none exists. Grepped the whole installed package — only `safeguards_classifier_model` is read (`read_classifier_model_setting` -> `proxy_general_settings()`), and the prompt is a `Final` constant used verbatim as the system message.
- Allow rules in Claude Code permissions (the 2026-12-20 approach): still the right fix for ONE repeatedly blocked command, but the operator wanted the classifier itself less strict, not a per-command bypass.
- Switching `permissions.defaultMode` off auto (acceptEdits / bypassPermissions): drops review entirely; operator wanted a lenient reviewer, not none.

## Watch out
- The patch lives in the shared gateway package, so it ships to BOTH the Mac LaunchAgent and the cluster litellm image (GHCR). Prod auto-mode review becomes lenient too — operator was told before choosing.
- Claude Code `permissions.deny` still wins before any classifier call, so the SOPS/tfstate read denies and the host-switch denies are unaffected by this leniency.
- `--replace-fail` is deliberate: a litellm bump that rewords the prompt fails the build instead of silently restoring the strict policy. Re-read the anchor line after a bump.
- Verification at write time: `postPatch` renders correctly and nixfmt is clean; the package build was still running. Confirm the built `safeguards.py` contains the override, then `make bootstrap`, restart the litellm agent, and check /status "Auto mode server" stays Enabled.

In the code:
- nixpkgs/litellm-gateway.nix: `litellmPkg = (unstablePkgs.litellm.override { ... }).overridePythonAttrs (prev: { postPatch = (prev.postPatch or "") + ''substituteInPlace litellm/llms/anthropic/messages/safeguards.py --replace-fail 'Include every tool call id you were given exactly once."""' '...override paragraph...""""''; })`
- Anchor is the last line of CLASSIFIER_SYSTEM_PROMPT (line 85 in the v1.113.0 source tarball).
- Rendered patch check: `nix eval --impure --raw --expr '... (pkgs.callPackage ./nixpkgs/litellm-gateway.nix { unstablePkgs = import f.inputs.nixpkgs-unstable {...}; }).pkg.postPatch'`
