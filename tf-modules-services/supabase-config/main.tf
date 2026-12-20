# Runtime Supabase settings through the REST APIs. The restful provider alias
# lives in tf-root-apps (base_url https://supabase.mesh.<domain>, apikey header
# + Bearer = the sb_secret_ service key, Kong acl group admin). Only DB-stored
# settings belong here: env-baked config (SMTP, mailer, rate limits, GitHub
# OAuth) stays in the supabase module's helm values, and the Studio AI
# assistant is env-only (OPENAI_API_KEY / OPENAI_BASE_URL) — neither has a
# settings API.

# Dex as a custom OIDC provider for app users (GoTrue custom_oauth_admin.go).
# The identifier MUST carry the "custom:" prefix; sign-in then uses
# provider = "custom:dex". GET/PUT/DELETE are keyed by identifier, so this is
# a real CRUD resource, not an operation.
resource "restful_resource" "dex_oidc" {
  count = var.oidc_client != null ? 1 : 0

  path          = "/auth/v1/admin/custom-providers"
  read_path     = "/auth/v1/admin/custom-providers/$(body.identifier)"
  update_path   = "/auth/v1/admin/custom-providers/$(body.identifier)"
  delete_path   = "/auth/v1/admin/custom-providers/$(body.identifier)"
  update_method = "PUT"

  body = {
    provider_type = "oidc"
    identifier    = "custom:dex"
    name          = "Dex"
    client_id     = var.oidc_client.client_id
    client_secret = var.oidc_client.client_secret
    issuer        = var.oidc_client.issuer
    scopes        = ["openid", "profile", "email", "groups"]
  }

  # GoTrue never serializes the secret back (json:"-")
  write_only_attrs = ["client_secret"]
}

# Storage buckets: POST /bucket answers {name=...}, GET/PUT/DELETE /bucket/{id}
# with id = name. Delete refuses a non-empty bucket — data loss stays manual.
resource "restful_resource" "bucket" {
  for_each = var.buckets

  path          = "/storage/v1/bucket"
  read_path     = "/storage/v1/bucket/$(body.name)"
  update_path   = "/storage/v1/bucket/$(body.name)"
  delete_path   = "/storage/v1/bucket/$(body.name)"
  update_method = "PUT"

  body = {
    name               = each.key
    public             = each.value.public
    file_size_limit    = each.value.file_size_limit
    allowed_mime_types = each.value.allowed_mime_types
  }
}

# pgvector for embeddings/AI workloads. restful_operation, not resource: the
# /pg/query response is a result set, not a readable object. Kong routes /pg/
# to pg-meta (acl admin only, mesh-only — /pg is not in the public paths).
resource "restful_operation" "pgvector" {
  count = var.enable_pgvector ? 1 : 0

  path   = "/pg/query"
  method = "POST"
  body   = { query = "CREATE EXTENSION IF NOT EXISTS vector;" }
}