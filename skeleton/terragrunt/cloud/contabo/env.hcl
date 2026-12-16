locals {
  env         = get_env("ENV_NAME", "prod")
  wrapper     = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))
  input_vars = {
    contabo_credentials = local.secret_vars.contabo_credentials
    contabo_instance    = local.secret_vars.contabo_instance
    node_hostname       = "contabo-master-0"
    object_storage      = local.secret_vars.object_storage
    object_storage_id   = local.secret_vars.object_storage_id
  }
}