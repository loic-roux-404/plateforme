# Bootstrap unit: creates the Contabo S3 bucket that holds every other prod
# unit's terraform state. Its OWN state stays on the local backend (root.hcl
# excludes cloud/state from the s3 switch) — a bucket cannot hold the state
# that creates it. Apply this unit first, once: paas tg cloud/state apply.
include "root" {
  path   = find_in_parent_folders("root.hcl")
  expose = true
}

terraform {
  source = "${include.root.locals.base}//tf-modules-cloud//contabo-s3${include.root.locals.suffix}"
}

locals {
  os = read_terragrunt_config("env.hcl").locals.secret_vars.object_storage
  # region is optional in the wrapper YAML (tf-root-paas defaults it to eu2)
  region      = try(local.os.region, "eu2")
  s3_endpoint = try(local.os.s3_url, "") != "" ? local.os.s3_url : "https://${local.region}.contabostorage.com"
}

# The contabo-s3 module carries no provider block (tf-root-paas supplies one
# in the paas layer); this standalone unit generates its own.
generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<EOF
provider "aws" {
  region     = "${local.region}"
  access_key = "${local.os.access_key}"
  secret_key = "${local.os.secret_key}"

  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_region_validation      = true
  skip_metadata_api_check     = true

  s3_use_path_style = true

  endpoints {
    s3 = "${local.s3_endpoint}"
  }
}
EOF
}
