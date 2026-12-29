# Terraform state in S3 and CD alignment

Prod (contabo) Terraform state lives in a Contabo S3 bucket so CI/CD plans
against exactly what the operator deployed. The local environment keeps the
on-disk backend. This page is the migration runbook and the CD secret
contract; the configuration itself ships in `skeleton/terragrunt/root.hcl`
and the `cloud/state` bootstrap unit.

## Where each state lives

| Unit | Backend | Key / path |
|------|---------|------------|
| `cloud/state` (bootstrap) | local | `terragrunt/.terragrunt/prod/cloud/state/terraform.tfstate` |
| `cloud/contabo` | s3 | `plateforme-tfstate/prod/cloud/contabo/terraform.tfstate` |
| `network/contabo` | s3 | `plateforme-tfstate/prod/network/contabo/terraform.tfstate` |
| `paas/contabo` | s3 | `plateforme-tfstate/prod/paas/contabo/terraform.tfstate` |
| `apps/contabo` | s3 | `plateforme-tfstate/prod/apps/contabo/terraform.tfstate` |
| `t3/contabo` (desktop-only) | s3 | `plateforme-tfstate/prod/t3/contabo/terraform.tfstate` |
| every `*/local` unit | local | unchanged |

`cloud/state` creates the bucket through the existing
`tf-modules-cloud/contabo-s3` module, so its own state must stay local: a
bucket cannot hold the state that creates it. It is operator-only — CI never
plans it. `force_destroy = false` keeps a destroy from deleting a bucket that
still holds state.

The backend credentials are the same `object_storage` values the cloud layer
already decrypts from the wrapper SOPS file (`prod.yaml`). Terragrunt embeds
them in the generated `backend.tf` (gitignored, together with the generated
`provider.tf` of `cloud/state`). No extra local secret plumbing is needed.

Locking uses the Terraform S3-native lockfile (`use_lockfile = true`,
conditional writes — no DynamoDB on Contabo). If the endpoint ever rejects
conditional PUTs, set `use_lockfile = false` in `root.hcl` and keep a single
writer: the CI workflow's `terraform-contabo` concurrency group already
serialises runs, so do not run a local apply while CI plans.

## One-time migration runbook

Run from the plateforme checkout, in this order. Each `init -migrate-state`
copies the current local state into the bucket; the on-disk file stays as a
pre-migration backup (it goes stale afterwards — `paas ssh` and `paas down`
read state through terragrunt, not from the file).

```sh
# 1. Install the new structure into the wrapper (env.hcl preserved, state untouched)
PLATFORM_DIR="$PWD" make -C secrets sync

# 2. Create the state bucket (bootstrap unit, local state)
(cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg cloud/state apply -auto-approve)

# 3. Migrate each prod unit, dependency order
for layer in cloud/contabo network/contabo paas/contabo apps/contabo; do
  (cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg "$layer" init -migrate-state -force-copy)
done
```

`init -migrate-state` only copies when the unit's terragrunt cache dir still
records the old local backend. If terragrunt resolved a fresh cache dir (the
source mode changed, e.g. `PLATFORM_DIR` vs git pin), init succeeds but copies
nothing — verify with `nix run github:loic-roux-404/plateforme#paas -- tg <layer> state list`, and when it reports no
state, push the local file explicitly:

```sh
(cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg <layer> state push \
  "$PWD/terragrunt/.terragrunt/prod/<layer>/terraform.tfstate")
```

Then continue:

```sh

# 4. Prove the migration changed nothing: every plan must be empty
for layer in cloud/contabo network/contabo paas/contabo apps/contabo; do
  (cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg "$layer" plan -detailed-exitcode)
done
```

Rollback: re-sync a pre-migration `root.hcl` (backend `local`) and run
`nix run github:loic-roux-404/plateforme#paas -- tg <layer> init -migrate-state -force-copy` again — the state is
copied back from S3 to disk. Do this before deleting the bucket, and never
delete the local backup copies until the S3 state has proven itself.

## CI/CD: `terraform-apply.yml`

The workflow lives in the **wrapper repo** (`org-404/secrets`,
`.github/workflows/terraform-apply.yml`) — CD is triggered from the repo that
owns the pin and the secrets, never from plateforme. Its golden source is
`skeleton/.github/workflows/terraform-apply.yml` in plateforme; `paas init` /
wrapper `make update` sync it like the terragrunt structure. Edit the golden
source, then ship (commit plateforme, bump the wrapper lock, push the wrapper).

Manual dispatch (`gh workflow run terraform-apply.yml --repo org-404/secrets`)
checks out the wrapper itself with the default `GITHUB_TOKEN` (no cross-repo
token), installs terraform/terragrunt/sops with `nix profile install`, and
applies **all** contabo layers in dependency order with one command:

```sh
terragrunt --non-interactive run --all --filter '*/contabo' --filter '!./t3/**' --working-dir terragrunt \
  apply -- -auto-approve -input=false -lock-timeout=120s
```

The `*/contabo` filter matches exactly the four prod units plus one more
that the pinned negative filter removes: `t3/contabo` is desktop-only — its
topology includes the desktop's own T3 server, so it is applied from the
desktop with `paas t3 apply contabo`
([9. AI environment](9-ai-environment.md#declarative-topology-terraform-provider)),
never by a runner. The step always passes `--filter '!./t3/**'`, so no
`layers` value can sweep it in. Never matched either: `cloud/state`
(operator-only bootstrap) and the local env. The `layers`
dispatch input overrides that filter: `layers=paas/contabo` applies only the
paas layer (a NetBird/proxy change) and leaves the node alone, since
filtered-out dependencies are excluded by default. The default run also
redeploys the node whenever the pinned nix config changed. A run that
ends with `Apply complete! 0 added, 0 changed, 0 destroyed` on every layer
means CI state matches the deployed infrastructure. Debug failures from the
run log (`gh run view --log-failed`). The `terraform-contabo` concurrency
group serialises runs; do not run a local apply at the same time.

`run --all` parses every unit before executing anything, and dependency
outputs are null during that discovery pass. The `env.hcl` templates
therefore wrap every dependency-output access in `try(..., <empty>)`; real
runs still fetch real outputs (a failed fetch errors at the dependency
block, not silently). `mock_outputs` on the dependency blocks does NOT work
here: the outputs are consumed through `read_terragrunt_config` indirection,
which discovery does not inject mocks into.

The workflow resolves modules and the `nix_flake` input from the wrapper's
**locked** plateforme pin (`flake.lock`), exactly like the `paas` flake app does — not
from the branch the workflow file runs on. To test module changes in CI,
bump the wrapper lock first (`make -C secrets update` after a green
bootstrap), per the distribution contract.

### Repository secrets

Two kinds, on the wrapper repo `org-404/secrets`:

**Published by Terraform.** `NETBIRD_SETUP_KEY`, `S3_ACCESS_KEY`,
`S3_SECRET_KEY`, `KUBE_CA` and the Dex client go to every repo in the
`org-404` organization *and* to the repos in `netbird_ci_extra_secret_repos`
(bare names) under `netbird_ci_extra_secret_owner`. The wrapper repo is in
`ignored_repos` (it gets no app bucket / CI namespace), so list it there:
`netbird_ci_extra_secret_owner = "org-404"` +
`netbird_ci_extra_secret_repos = ["secrets"]` — the skeleton
`paas/contabo/env.hcl` template ships this. Without it, the wrapper's `NETBIRD_SETUP_KEY` is a hand-set copy
that goes stale on every rotation. Each paas apply refreshes them.

**Manual, one-time** — not Terraform-managed inputs, and they do not rotate:

```sh
gh secret set SOPS_AGE_KEY --repo org-404/secrets    # age key that opens prod.yaml
# Node deploy: the network layer SSHes to the node (nixos-rebuild) and derives the
# age recipient from the same key; the cloud layer reads the pubkey. Use the key the
# node already trusts (operator key for now; a dedicated CI key is the later goal).
gh secret set DEPLOY_SSH_PRIVATE_KEY --repo org-404/secrets < ~/.ssh/id_ed25519
```

No `WRAPPER_REPO_TOKEN` anymore: the workflow checks out its own repo with the
default `GITHUB_TOKEN`.

**If the CI NetBird key expires.** A run fails at "Join NetBird mesh" with
`couldn't add peer: setup key is invalid`, and CI cannot fix it itself: the
apply that rotates the key needs the mesh join that the key enables. Its
lifetime (`netbird_ci_key_lifetime_hours`, days in prod) is what keeps a quiet
week from locking CI out. To recover, rotate just the key locally — it needs
no cluster or mesh, only the NetBird API and the S3 backend:

```sh
(cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg paas/contabo apply \
  -target=module.netbird.time_rotating.netbird_ci_key \
  -target=module.netbird.netbird_setup_key.ci)
# then the next paas apply publishes it; without netbird_ci_extra_secret_repos:
(cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg paas/contabo output -raw netbird_ci_setup_key) \
  | gh secret set NETBIRD_SETUP_KEY --repo org-404/secrets
```

Keep `-refresh` on: `time_rotating` only notices a rotation is due during
refresh, so `-refresh=false` reports "No changes" and renews nothing.

The runner installs the SSH key at `~/.ssh/id_ed25519` (the deploy's default
`ssh_connection`) and joins NetBird before applying. Public SSH is open
(`paas.user.sshGate` off), so the deploy reaches the node's public IP; if the gate
is ever enabled, the deploy must dial the node over the mesh instead.

**SOPS requirement for CD deployments:** the wrapper secrets repo must carry
`object_storage` (`access_key`, `secret_key`, `region`, `s3_url`) in
`prod.yaml` — it is both the backend credential source and a CD requirement.
`SOPS_AGE_KEY` should be a **dedicated CI age recipient** added to the
wrapper `.sops.yaml` (then `sops updatekeys prod.yaml`), not the operator's
personal key: a CI leak then costs one recipient rotation, not the operator
identity.

### Security note

Terraform state contains every platform secret in plaintext (decrypted SOPS
inputs, generated passwords, tokens). The Contabo S3 keys are distributed
org-wide to consumer repo CI (`S3_ACCESS_KEY`/`S3_SECRET_KEY`), so any
consumer CI can read the full platform state from the bucket. Prefer a
dedicated credential scoped to the state bucket if Contabo supports it, and
rotate the org-wide keys if that exposure is not acceptable.
