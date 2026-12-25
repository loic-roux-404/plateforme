locals {
  env          = get_env("ENV_NAME", "prod")
  dependencies = read_terragrunt_config(find_in_parent_folders("dependencies.hcl"))
  wrapper      = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars  = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))
  input_vars = merge(try(local.dependencies.dependency.network.outputs, {}),
    try(local.dependencies.dependency.paas.outputs, {}), local.secret_vars, {
      storage_class            = "longhorn"
      smtp_relay_storage_class = "longhorn"
      # 2026-12 prod window: n8n deleted (windmill covers its use cases),
      # mail relay stays off. Explicit here so prod.yaml flags cannot
      # re-enable them by accident.
      enable_n8n        = false
      enable_supabase   = true
      enable_mail_relay = false
      enable_windmill   = true
      # ClusterIP-only browser automation for in-cluster MCP clients.
      enable_playwright_mcp = true
      # windmill-extra (LSP + debugger) and the public websocket ingress:
      # the mesh proxy only dials windmill-app, so /ws/* needs this route
      windmill_enable_extra = true
      # The pre-mesh paas state has no enable_mesh output; the apps gate must
      # not block the teardown. The re-applied paas layer outputs true anyway.
      enable_mesh = true
      # Shared LiteLLM gateway: enables itself once the env YAML carries the
      # opencode_api_key / zai_api_key / alibaba_token_api_key provider keys
      # (same names as darwin.yaml). Image: ghcr.io/<repo>/litellm:latest,
      # rebuilt by .github/workflows/litellm-image.yml on config edits.
      enable_litellm = try(local.secret_vars.opencode_api_key, "") != ""
  })
}