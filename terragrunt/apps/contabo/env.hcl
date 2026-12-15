locals {
  env          = get_env("ENV_NAME", "prod")
  dependencies = read_terragrunt_config(find_in_parent_folders("dependencies.hcl"))
  secret_vars  = yamldecode(sops_decrypt_file(find_in_parent_folders("secrets/${local.env}.yaml")))
  input_vars = merge(local.dependencies.dependency.network.outputs, 
    local.dependencies.dependency.paas.outputs, local.secret_vars, {
      storage_class            = "longhorn"
      smtp_relay_storage_class = "longhorn"
      # 2026-12 prod window: n8n deleted (windmill covers its use cases),
      # supabase/mail relay stay off. Explicit here so prod.yaml flags cannot
      # re-enable them by accident.
      enable_n8n        = false
      enable_supabase   = false
      enable_mail_relay = false
      enable_windmill   = true
      # The pre-mesh paas state has no enable_mesh output; the apps gate must
      # not block the teardown. The re-applied paas layer outputs true anyway.
      enable_mesh = true
    })
}
