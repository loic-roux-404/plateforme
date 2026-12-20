variable "oidc_client" {
  description = "Dex OIDC client for Supabase app-user SSO (paas layer client id 'supabase'): null registers no custom provider. issuer is the Dex base URL; GoTrue discovers endpoints from <issuer>/.well-known/openid-configuration."
  type = object({
    client_id     = string
    client_secret = string
    issuer        = string
  })
  sensitive = true
  default   = null
}

variable "buckets" {
  description = "Storage buckets keyed by name. Destroy fails on a non-empty bucket (storage-api refuses) — empty it first."
  type = map(object({
    public             = optional(bool, false)
    file_size_limit    = optional(number)
    allowed_mime_types = optional(list(string))
  }))
  default = {}
}

variable "enable_pgvector" {
  description = "CREATE EXTENSION IF NOT EXISTS vector via pg-meta (idempotent). Embeddings/AI workloads need it."
  type        = bool
  default     = true
}