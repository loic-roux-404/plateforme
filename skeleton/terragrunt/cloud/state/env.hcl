locals {
  env         = get_env("ENV_NAME", "prod")
  wrapper     = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))

  # Operator data: the state bucket every other prod unit writes into
  # (root.hcl reads this name; keep both in sync when renaming).
  state_bucket = "plateforme-tfstate"

  input_vars = {
    bucket_name   = local.state_bucket
    force_destroy = false # never delete a bucket that still holds state
    tags = {
      purpose    = "terraform-state"
      managed-by = "terragrunt"
    }
  }
}
