# Pin resolution lives here as ENV VARS set by the `paas` script:
#   PLATEFORME_REV   locked commit (from the wrapper flake.lock) — git source ?ref
#   PLATFORM_DIR     set → use that plateforme checkout instead of GitHub
# Units read these via `include "root" { expose = true }` → include.root.locals.*
# Raw terragrunt (not via paas): PLATEFORME_REV defaults to `main` (floating);
# pin it explicitly with PLATEFORME_REV=$(jq -r .nodes.plateforme.locked.rev flake.lock)
locals {
  # root = wrapper/terragrunt (dir of this file). NOTE: get_parent_terragrunt_dir()
  # returns the UNIT dir here (no parent terragrunt.hcl above units) — never use
  # it to climb; find_in_parent_folders("root.hcl") is the reliable anchor.
  root = dirname(find_in_parent_folders("root.hcl"))
  env  = read_terragrunt_config("env.hcl")
  dir  = get_env("PLATFORM_DIR", "")
  # default = main so raw terragrunt runs work; caveat: they float on the
  # branch (no pin). `paas`/Makefile always export the locked rev.
  rev    = get_env("PLATEFORME_REV", "main")
  base   = local.dir != "" ? local.dir : "git::https://github.com/loic-roux-404/plateforme.git"
  suffix = local.dir != "" ? "" : "?ref=${local.rev}"

  # prod (contabo) state lives in the Contabo S3 bucket bootstrapped by the
  # cloud/state unit. That unit and every local-env unit stay on the local
  # backend: the bucket must exist before any state can live inside it.
  # See docs/12-state-cd.md (plateforme) for the migration runbook.
  use_s3      = local.env.locals.env == "prod" && path_relative_to_include() != "cloud/state"
  os          = try(local.env.locals.secret_vars.object_storage, {})
  s3_endpoint = try(local.os.s3_url, "") != "" ? local.os.s3_url : "https://${try(local.os.region, "eu2")}.contabostorage.com"

  # Backend blocks as strings: an HCL ternary on the remote_state config
  # object fails type unification (s3 and local take different attributes),
  # and two heredocs cannot sit directly in one ternary — so render here,
  # pick in the generate block below.
  backend_s3    = <<EOF
terraform {
  backend "s3" {
    bucket     = "${try(local.env.locals.state_bucket, "plateforme-tfstate")}"
    key        = "${local.env.locals.env}/${path_relative_to_include()}/terraform.tfstate"
    region     = "${try(local.os.region, "eu2")}"
    endpoints  = { s3 = "${local.s3_endpoint}" }
    # Same credentials the cloud layer already decrypts from the wrapper SOPS
    # file — no extra secret plumbing for the backend. CI mirrors them as
    # AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY (repo secrets S3_ACCESS_KEY /
    # S3_SECRET_KEY); the generated backend.tf values win and are identical.
    access_key = "${try(local.os.access_key, "")}"
    secret_key = "${try(local.os.secret_key, "")}"

    use_path_style              = true # Contabo S3: path-style, not virtual-hosted
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_requesting_account_id  = true
    skip_region_validation      = true

    # S3-native locking (conditional writes), no DynamoDB on Contabo.
    # If the endpoint rejects conditional PUTs, set false and keep a single
    # writer (the CI concurrency group already serialises runs).
    use_lockfile = true
  }
}
EOF
  backend_local = <<EOF
terraform {
  backend "local" {
    path = "${local.root}/.terragrunt/${local.env.locals.env}/${path_relative_to_include()}/terraform.tfstate"
  }
}
EOF
}

generate "backend" {
  path      = "backend.tf"
  if_exists = "overwrite_terragrunt"
  contents  = local.use_s3 ? local.backend_s3 : local.backend_local
}

# exclude_from_copy only applies to the PLATFORM_DIR local-path case (terragrunt
# copies the repo root from the first `//`); git sources bypass it.
terraform {
  exclude_from_copy = [
    ".git",
    ".direnv",
    ".terragrunt",
    ".terragrunt-cache",
    # nested wrapper clone (when PLATFORM_DIR points at plateforme with the
    # wrapper cloned inside): SOPS files + .terragrunt-cache recursion
    "secrets",
    "secrets-skeleton",
    "docs",
    "skeleton",
    "nixos",
    "nixos-darwin",
    "nixos-options",
    "nix-lib",
    "nixpkgs",
    "result",
    "result/*",
    "*.nix"
  ]
}

inputs = local.env.locals.input_vars

# Milestone 2 (after local cloud+network is green): paas/local and apps/local
# units follow the same shape as cloud/local + network/local, with env.hcl
# pulling cross-layer outputs via dependencies.hcl.
