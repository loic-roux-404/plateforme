locals {
  n8n_hostname = "${var.n8n_subdomain}.${var.paas_base_domain}"

  # Windmill SSO rides the paas layer's Dex client id "windmill" (its
  # redirect URI is windmill's mesh callback). Missing client (paas state
  # predates it, dex off) -> no SSO entry, password login only.
  windmill_oidc_client = try([
    for client in var.dex_clients : client if client.id == "windmill"
  ][0], null)

  # Supabase app-user SSO rides the paas layer's Dex client id "supabase"
  # (redirect https://supabase.<domain>/auth/v1/callback). Missing client
  # (paas state predates it) -> no custom provider registered.
  supabase_oidc_client = try([
    for client in var.dex_clients : client if client.id == "supabase"
  ][0], null)

  # AI features ride the shared gateway: in-cluster Service DNS (no TLS
  # hairpin through the public ingress). Off when the gateway is not deployed.
  litellm_base_url = var.enable_litellm ? "http://litellm.litellm.svc.cluster.local:4000/v1" : ""
  litellm_api_key  = var.enable_litellm ? module.litellm[0].litellm_master_key : ""
}

module "n8n" {
  credentials                 = try(module.openbao_credentials[0].values["n8n"], {})
  source                      = "../tf-modules-services/n8n"
  count                       = var.enable_n8n ? 1 : 0
  n8n_hostname                = local.n8n_hostname
  cert_manager_cluster_issuer = var.cert_manager_cluster_issuer
  mesh_host                   = "n8n.mesh.${var.paas_base_domain}"
  public_paths                = var.n8n_public_paths
  storage_class               = var.storage_class
  postgres_persistence_size   = var.n8n_postgres_persistence_size
  n8n_persistence_size        = var.n8n_persistence_size
}

module "mail-relay" {
  source                    = "../tf-modules-services/smtp-relay"
  count                     = var.enable_mail_relay ? 1 : 0
  relay_username            = var.smtp_main_username
  relay_password            = var.smtp_main_password
  persistence_size          = var.smtp_relay_persistence_size
  persistence_storage_class = var.smtp_relay_storage_class
}

module "supabase" {
  credentials = try(module.openbao_credentials[0].values["supabase"], {})
  source      = "../tf-modules-services/supabase"
  count       = var.enable_supabase ? 1 : 0
  domain      = "supabase.${var.paas_base_domain}"

  smtp_host                   = var.enable_mail_relay ? module.mail-relay[0].smtp_infos.host : ""
  smtp_port                   = var.enable_mail_relay ? module.mail-relay[0].smtp_infos.port : 587
  smtp_user                   = var.smtp_main_username
  smtp_pass                   = var.smtp_main_password
  cert_manager_cluster_issuer = var.cert_manager_cluster_issuer
  storage_class               = var.storage_class
  persistence_minio_size      = var.supabase_minio_persistence_size

  public_paths = var.supabase_public_paths

  # GitHub OAuth for Supabase application users (GoTrue). Credentials come from
  # the SOPS-encrypted env YAML. Enabled only when credentials are present so
  # environments without the supabase key (e.g. local) keep OAuth disabled.
  github_oauth_enabled       = var.supabase.github.client_id != "" && var.supabase.github.client_secret != ""
  github_client_id           = var.supabase.github.client_id
  github_client_secret       = var.supabase.github.client_secret
  github_redirect_allow_list = []

  # Studio AI assistant rides the shared gateway (same locals as windmill).
  litellm_base_url = local.litellm_base_url
  litellm_api_key  = local.litellm_api_key
}

# Runtime settings via the REST APIs (provider alias below). No cycle: the
# supabase module itself never uses the restful provider, so the alias may
# consume its key output.
module "supabase_config" {
  source = "../tf-modules-services/supabase-config"
  count  = var.enable_supabase ? 1 : 0

  providers = {
    restful = restful.supabase
  }

  # The provider token only references the module OUTPUT, so without this the
  # REST calls race the helm upgrade and hit the previous Kong (stale key
  # credentials -> 401) while the release is still rolling.
  depends_on = [module.supabase]

  oidc_client = local.supabase_oidc_client != null ? {
    client_id     = local.supabase_oidc_client.id
    client_secret = local.supabase_oidc_client.secret
    issuer        = "https://dex.${var.paas_base_domain}"
  } : null

  buckets = var.supabase_buckets
}

# SUPERADMIN_SECRET: windmill authenticates any Bearer equal to this env as a
# full superadmin (server-only, read at startup). Generated here, not in the
# module, because the restful provider above consumes it — a module output
# would cycle. Rotation: taint the resource.
resource "random_password" "windmill_superadmin" {
  count   = var.enable_windmill ? 1 : 0
  length  = 48
  special = false
}

module "windmill" {
  credentials   = try(module.openbao_credentials[0].values["windmill"], {})
  source        = "../tf-modules-services/windmill"
  count         = var.enable_windmill ? 1 : 0
  storage_class = var.storage_class
  mesh_host     = "windmill.mesh.${var.paas_base_domain}"

  enable_extra                = var.windmill_enable_extra
  ws_public_host              = "windmill-ws.${var.paas_base_domain}"
  cert_manager_cluster_issuer = var.cert_manager_cluster_issuer
  k8s_ingress_class           = var.k8s_ingress_class
  superadmin_secret           = try(module.openbao_credentials[0].values["windmill"].superadmin_secret, one(random_password.windmill_superadmin[*].result))

  oidc_client = local.windmill_oidc_client != null ? {
    client_id     = local.windmill_oidc_client.id
    client_secret = local.windmill_oidc_client.secret
    issuer        = "https://dex.${var.paas_base_domain}"
  } : null

  litellm_base_url = local.litellm_base_url
  litellm_api_key  = local.litellm_api_key
}

module "playwright_mcp" {
  source = "../tf-modules-services/playwright-mcp"
  count  = var.enable_playwright_mcp ? 1 : 0
}

module "litellm" {
  credentials           = try(module.openbao_credentials[0].values["litellm"], {})
  source                = "../tf-modules-services/litellm"
  count                 = var.enable_litellm ? 1 : 0
  mesh_host             = "litellm.mesh.${var.paas_base_domain}"
  opencode_api_key      = var.opencode_api_key
  zai_api_key           = var.zai_api_key
  alibaba_token_api_key = var.alibaba_token_api_key
  registry_username     = var.github_username
  registry_password     = var.github_token
}

output "playwright_mcp_url" {
  description = "Cluster-internal Streamable HTTP MCP endpoint"
  value       = var.enable_playwright_mcp ? module.playwright_mcp[0].mcp_url : null
}

output "litellm_master_key" {
  description = "Gateway master key — CI/client auth (Authorization: Bearer / x-api-key) on litellm_url"
  value       = var.enable_litellm ? module.litellm[0].litellm_master_key : null
  sensitive   = true
}

output "litellm_url" {
  description = "OpenAI- and Anthropic-compatible base URL of the shared gateway"
  value       = var.enable_litellm ? module.litellm[0].litellm_url : null
}

output "n8n_encryption_key" {
  description = "n8n credentials encryption key — required to restore imported credentials (see plan C phase 0 dump)"
  value       = var.enable_n8n ? module.n8n[0].n8n_encryption_key : null
  sensitive   = true
}

output "supabase_dashboard_username" {
  description = "Supabase Studio login (username) — printed after apply for the operator to test login"
  value       = var.enable_supabase ? module.supabase[0].supabase_dashboard_username : null
  sensitive   = true
}

output "supabase_dashboard_password" {
  description = "Supabase Studio login (password) — printed after apply for the operator to test login"
  value       = var.enable_supabase ? module.supabase[0].supabase_dashboard_password : null
  sensitive   = true
}

output "supabase_publishable_key" {
  description = "Supabase client-side API key (sb_publishable_...) for supabase-js — replaces the legacy anon key"
  value       = var.enable_supabase ? module.supabase[0].supabase_publishable_key : null
  sensitive   = true
}

output "supabase_secret_key" {
  description = "Supabase server-side API key (sb_secret_...) — bypasses RLS, keep server-side only"
  value       = var.enable_supabase ? module.supabase[0].supabase_secret_key : null
  sensitive   = true
}

output "supabase_s3" {
  description = "Supabase S3 credentials + endpoints (public storage-api S3 protocol, in-cluster MinIO) for lakehouse clients"
  value       = var.enable_supabase ? module.supabase[0].supabase_s3 : null
  sensitive   = true
}

# Credential view contents. The server is the paas layer's openbao module;
# its output carries the connection and the entries only that layer knows
# (CI credentials, Dex client secrets, node admin). The service credentials
# come from this layer's own modules.
locals {
  openbao_oidc_client = try([
    for client in var.dex_clients : client if client.id == "openbao"
  ][0], null)

  # Seeds for the store: the RAW generators of each enabled service. The
  # store wins once an entry exists, so these only matter on a fresh env.
  openbao_service_seeds = merge(
    var.enable_supabase ? {
      supabase = merge(module.supabase[0].credentials, {
        url = "https://supabase.mesh.${var.paas_base_domain}"
      })
    } : {},
    var.enable_litellm ? {
      litellm = module.litellm[0].credentials
    } : {},
    var.enable_windmill ? {
      windmill = merge(module.windmill[0].credentials, {
        superadmin_secret = one(random_password.windmill_superadmin[*].result)
      })
    } : {},
    var.enable_n8n ? {
      n8n = module.n8n[0].credentials
    } : {},
  )
}

module "openbao_config" {
  source = "../tf-modules-services/openbao-config"
  # the presence bool is not secret (only the connection inside is): a
  # sensitive count would mark every module output sensitive, ui_url included
  count = nonsensitive(var.openbao != null) ? 1 : 0

  mesh_host       = "openbao.mesh.${var.paas_base_domain}"
  ops_group_claim = "${var.github_organization}:${var.github_ops_team}"

  oidc_client = local.openbao_oidc_client != null ? {
    client_id     = local.openbao_oidc_client.id
    client_secret = local.openbao_oidc_client.secret
    issuer        = "https://${var.dex_hostname}"
  } : null

  # local only: Dex's pebble certificate is not in the OpenBao image's roots,
  # and the discovery document is fetched when the OIDC method is written
  oidc_discovery_ca_pem = try(var.openbao.discovery_ca_pem, null)

}

# The store: seeded once from the raw generators, read back for every consumer.
# manage_policy = false — the paas layer owns the bootstrap policy.
module "openbao_credentials" {
  source = "../tf-modules-k8s/openbao-credentials"
  count  = nonsensitive(var.openbao != null) ? 1 : 0

  manage_policy = false
  seed          = local.openbao_service_seeds
}

output "openbao_ui_url" {
  description = "Credential view (mesh only): sign in with OIDC as an ops team member, read-only"
  # length(), not var.openbao != null: a sensitive condition would mark the
  # whole result sensitive and hide the URL from the operator
  value = length(module.openbao_config) > 0 ? module.openbao_config[0].ui_url : null
}
