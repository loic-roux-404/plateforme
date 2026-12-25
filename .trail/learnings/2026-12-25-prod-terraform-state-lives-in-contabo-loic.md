---
title: "Prod terraform state lives in Contabo S3; a fresh terragrunt cache dir needs state push, not init -migrate-state"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 28, tokens: 226602 }
id: l-3f3d56d1
scope: repo
status: active
src: agent
touches:
  - ".github/workflows/release-nixos.yml"
  - ".agents/local-skills/nix-platform/SKILL.md"
  - Makefile
  - README.md
  - agent/skills/nix-platform/SKILL.md
  - docs/9-ai-environment.md
  - flake.lock
  - flake.nix
  - nixos-darwin/t3code.nix
  - nixos/t3code.nix
---

## Decided
- Prod (contabo) unit state lives in the Contabo S3 bucket `plateforme-tfstate`, key `prod/<layer>/contabo/terraform.tfstate`. The bucket is created by a new bootstrap unit `cloud/state` (sources tf-modules-cloud/contabo-s3) whose OWN state stays local — a bucket cannot hold the state that creates it. Local-env units stay on the local backend.
- skeleton/terragrunt/root.hcl renders the backend with a `generate "backend"` block whose contents is a ternary on two heredoc LOCALS. Credentials come from the existing sops_decrypt_file object_storage values (region is optional in prod.yaml — default eu2).
- CI (.github/workflows/terraform-plan.yml) plans the four contabo layers against the wrapper's LOCKED pin (PLATEFORME_REV/REF exported like paas export_pin), never the workflow branch — matching the operator's apply provenance is what makes a clean plan possible.

## Tried and ruled out
- `remote_state` with a ternary config object: HCL type unification fails ("true and false result expressions must have consistent types" — s3 and local take different attributes). Two heredocs directly in one ternary also fail to parse ("Missing false expression in conditional"). Heredoc locals + string ternary is the working shape.
- `terragrunt init -migrate-state -force-copy` when terragrunt resolved a FRESH cache dir (source mode changed PLATFORM_DIR vs git pin): init succeeds but copies NOTHING — terraform has no old-backend record in the new working dir. Verify with `state list`; when empty, `./paas tg <layer> state push <abs path to local tfstate>` uploads it (serial/lineage checked, local file untouched). network/paas/apps had stable cache dirs and migrated via init normally.

## Watch out
- Terragrunt HCL parse-error diagnostics PRINT SOPS-decrypted values (the S3 access/secret keys appeared in the log during the type-unification failure). Rotate keys that surface this way.
- Pre-existing prod drift surfaced by the first pin-based plans: network state was last applied from `git+file:///private/tmp/paas-deploy-tree` — deploy triggers + cache-dir filenames differ from the locked pin, so plan shows deploy replacement until a prod apply from the pin (real nixos-rebuild, operator decision). paas plan shows netbird_group.ops-prod removing peer dchti1o4fkgc73adlbi0 (in state, not in env.hcl netbird_ops_peers).
- use_lockfile=true (S3 conditional writes) worked against Contabo eu2 for state push/list — no DynamoDB needed.

In the code: skeleton/terragrunt/root.hcl (backend locals + generate), skeleton/terragrunt/cloud/state/{terragrunt.hcl,env.hcl}, skeleton/paas (node_ip via terragrunt output; down file-gates local-only), docs/12-state-cd.md (runbook + CI secret contract), .github/workflows/terraform-plan.yml.
