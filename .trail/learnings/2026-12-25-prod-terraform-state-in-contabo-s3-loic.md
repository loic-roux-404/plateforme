---
title: "Prod terraform state in Contabo S3: state push for fresh cache dirs, try() guards for run-all discovery"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 16, tokens: 55479 }
id: l-0d941b1e
scope: repo
status: active
replaces: l-3f3d56d1
src: agent
touches:
  - ".agent/scratchpad.md"
  - ".github/workflows/terraform-apply.yml"
  - docs/12-state-cd.md
  - AGENTS.md
  - flake.lock
  - skeleton/terragrunt/root.hcl
---

## Decided
- Prod unit state lives in Contabo S3 bucket `plateforme-tfstate` (key `prod/<layer>/contabo/terraform.tfstate`), created by bootstrap unit `cloud/state` whose own state stays local. Local env stays on disk. root.hcl renders the backend via a `generate` block: ternary on two heredoc LOCALS (remote_state config ternary fails HCL type unification; two heredocs cannot sit in one ternary).
- CI = .github/workflows/terraform-apply.yml: nix profile install terraform/terragrunt/sops, then ONE command `terragrunt run --all --filter '*/contabo' --working-dir terragrunt apply -- -auto-approve`. Filter matches exactly the 4 prod units. Pin = wrapper flake.lock (PLATEFORME_REV/REF exported like paas export_pin), never the workflow branch.
- env.hcl wraps every dependency-output access in try(..., empty): run --all discovery parses all units with null dependency outputs. mock_outputs does NOT work through the read_terragrunt_config indirection this repo uses.

## Tried and ruled out
- init -migrate-state on a fresh terragrunt cache dir (source mode changed): copies NOTHING, no old-backend record. Verify with state list; upload with `./paas tg <layer> state push <abs local tfstate path>`.
- mock_outputs on dependency blocks for run-all discovery: outputs consumed via read_terragrunt_config stay null; try() in env.hcl is the fix.

## Watch out
- Terragrunt HCL parse errors PRINT SOPS-decrypted values (S3 keys leaked to a log once — rotate).
- Pre-existing prod drift: network state applied from git+file:///private/tmp/paas-deploy-tree → pin-based apply re-runs the node deploy; paas ops-prod group state holds extra peer dchti1o4fkgc73adlbi0.
- use_lockfile=true works on Contabo eu2 (conditional writes, no DynamoDB).
- sops exec-env rejects nested maps; use `sops exec-file prod.yaml 'yq -r .key "{}" | gh secret set ...'` to move secrets without printing (prod.yaml is YAML — jq fails on it).

In the code: skeleton/terragrunt/root.hcl, cloud/state/, env.hcl try() guards, skeleton/paas (node_ip via terragrunt output), docs/12-state-cd.md, .github/workflows/terraform-apply.yml.
