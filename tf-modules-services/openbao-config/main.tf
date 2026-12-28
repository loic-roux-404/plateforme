# Contents of the credential view (apps layer). The server is the paas
# layer's tf-modules-k8s/openbao module; this module reaches its API over the
# mesh as the bootstrap userpass admin (vault provider in tf-root-apps).
#
# Everything here is reproducible from Terraform: the entries are written
# from layer outputs, so a wiped volume is restored by re-applying this layer.
# Turning the server off while these resources are still in state needs
# `state rm module.openbao_config[0]` first — the provider cannot authenticate
# to a server that no longer exists (docs/5-mesh-access.md).

# The mount is created by the server's self-init (paas layer) so the paas layer
# can write credentials before this layer runs. Forget it here without
# destroying it: the data must survive.
removed {
  from = vault_mount.platform

  lifecycle {
    destroy = false
  }
}

# Read and list only: the UI masks values and offers a copy button, and every
# write (create, update, delete, patch) is refused for an ops login.
data "vault_policy_document" "ops_read" {
  rule {
    path         = "${var.mount}/data/*"
    capabilities = ["read", "list"]
    description  = "read the credential entries"
  }

  rule {
    path         = "${var.mount}/metadata/*"
    capabilities = ["read", "list"]
    description  = "list entries and their versions in the UI"
  }
}

resource "vault_policy" "ops_read" {
  name   = "platform-read"
  policy = data.vault_policy_document.ops_read.hcl
}

# GitHub login through Dex. Missing client (paas state predates it) -> no
# OIDC method, userpass only; same shape as the supabase-config module.
resource "vault_jwt_auth_backend" "dex" {
  count = var.oidc_client != null ? 1 : 0

  path               = "oidc"
  type               = "oidc"
  description        = "Dex (GitHub org teams)"
  oidc_discovery_url = var.oidc_client.issuer
  # OpenBao fetches the discovery document when this resource is written (not
  # at first login, unlike GoTrue), so the server must trust the issuer's CA:
  # locally that is pebble, whose root is not in the image's bundle. null on
  # prod, where Let's Encrypt is already trusted.
  oidc_discovery_ca_pem = var.oidc_discovery_ca_pem
  oidc_client_id        = var.oidc_client.client_id
  oidc_client_secret    = var.oidc_client.client_secret
  bound_issuer          = var.oidc_client.issuer
  default_role          = "ops"
}

resource "vault_jwt_auth_backend_role" "ops" {
  count = var.oidc_client != null ? 1 : 0

  backend   = vault_jwt_auth_backend.dex[0].path
  role_name = "ops"
  role_type = "oidc"

  user_claim      = "email"
  groups_claim    = "groups"
  bound_audiences = [var.oidc_client.client_id]
  # Dex sends team names: <org>:<github_team>. An account outside the ops
  # team still authenticates at Dex, but the bound claim denies it a token.
  bound_claims = { groups = var.ops_group_claim }
  oidc_scopes  = ["openid", "email", "groups"]

  allowed_redirect_uris = [
    "https://${var.mesh_host}/ui/vault/auth/oidc/oidc/callback",
    "http://localhost:8250/oidc/callback", # bao login -method=oidc
  ]

  token_policies = [vault_policy.ops_read.name]
  token_ttl      = 28800 # one working session; the UI keeps the token in localStorage
}

# Keys are service names (not secret); the values are read from the sensitive
# map so they never appear in the plan. A sensitive for_each map is rejected
# by Terraform (AGENTS pitfall: github fan-out).
resource "vault_kv_secret_v2" "entry" {
  for_each = toset(nonsensitive(keys(var.entries)))

  mount     = var.mount
  name      = each.key
  data_json = jsonencode(var.entries[each.key])

  # soft delete only: these are credentials, a destroy must stay recoverable
  delete_all_versions = false
}
