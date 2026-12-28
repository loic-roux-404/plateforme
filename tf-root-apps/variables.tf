variable "dex_namespace" {
  description = "Namespace Dex runs in (paas layer)."
  default     = "dex"
}

variable "k8s_ingress_class" {
  description = "Ingress class for public app ingresses."
  type        = string
  default     = "nginx"
}

variable "dex_clients" {
  description = "Dex static clients (paas layer output `dex_clients`). Windmill SSO uses the client with id 'windmill'."
  type = list(object({
    id           = string
    redirectURIs = list(string)
    name         = string
    secret       = string
    public       = bool
  }))
  sensitive = true
  default   = []
}

variable "dex_hostname" {
  description = "Public hostname of Dex (OIDC issuer for app SSO)."
  default     = "dex.kube.test"
}

variable "n8n_subdomain" {
  description = "Subdomain of the n8n public host."
  default     = "n8n"
}

variable "paas_base_domain" {
  description = "Base domain of the platform."
  default     = "kube.test"
}

variable "k3s_endpoint" {
  description = "Apiserver endpoint (host) of the cluster."
  type        = string
}

variable "k3s_port" {
  description = "Apiserver port."
  default     = "6443"
}

variable "k3s_node_name" {
  description = "Name of the node in the cluster."
  type        = string
}

variable "github_organization" {
  description = "GitHub organization (Dex groups claim, repo integration)."
  default     = "org-404"
}

variable "github_apps_team" {
  description = "Apps team slug admitted to the apps workspace."
  default     = "apps-team-staging"
}

variable "k3s_config" {
  description = "Cluster CA and client certificate/key from the network layer (Kubernetes provider auth)."
  sensitive   = true
  type = object({
    cluster_ca_certificate = string
    client_certificate     = string
    client_key             = string
  })
}

variable "cert_manager_cluster_issuer" {
  description = "cert-manager ClusterIssuer that issues app ingress TLS certificates."
  type        = string
}

variable "github_token" {
  description = "GitHub API token for the apps-layer repo integration."
  type        = string
}

variable "github_username" {
  description = "GitHub username used by the apps-layer integration."
  type        = string
}

variable "enable_mesh" {
  description = "Admin UIs live on <app>.mesh.<paas_base_domain> behind the NetBird reverse proxy (paas layer output). Must be true: no admin ingress fallback exists."
  type        = bool
  default     = false

  validation {
    condition     = var.enable_mesh
    error_message = "Admin UIs would be public: enable_mesh must be true (the NetBird reverse proxy is the only admin path)."
  }
}

variable "github_ops_team" {
  description = "Ops team name (paas layer output). Dex sends <org>:<team name> as the groups claim; the credential view admits only that group."
  type        = string
  default     = "ops-team-staging"
}

# Paas layer output `openbao`: how to reach the credential view and the
# entries only that layer knows. null = the view is off (no server, no
# contents). Sensitive: it carries the bootstrap admin password.
variable "openbao" {
  description = "OpenBao connection + paas-layer entries (paas layer output). null when enable_openbao is off there."
  type = object({
    address  = string
    username = string
    password = string
    entries  = map(map(string))
    # internal ACME root (local only): the OpenBao server validates Dex's
    # discovery URL when the OIDC method is written. Optional so a paas state
    # predating it still validates.
    discovery_ca_pem = optional(string)
  })
  sensitive = true
  default   = null
}

variable "n8n_public_paths" {
  description = "n8n paths kept on the public host (webhooks and forms carry n8n's own auth)."
  type        = list(string)
  default     = ["/webhook", "/webhook-waiting", "/form", "/form-waiting"]
  validation {
    condition     = !contains(var.n8n_public_paths, "/") && alltrue([for p in var.n8n_public_paths : startswith(p, "/")])
    error_message = "n8n_public_paths must start with / and must not contain \"/\": a / on the public host reopens the admin UI."
  }
}

variable "supabase_public_paths" {
  description = "Supabase API paths kept on the public host (the Studio stays behind the gate)."
  type        = list(string)
  default     = ["/auth/v1", "/rest/v1", "/storage/v1", "/realtime/v1", "/functions/v1"]
  validation {
    condition     = !contains(var.supabase_public_paths, "/") && alltrue([for p in var.supabase_public_paths : startswith(p, "/")])
    error_message = "supabase_public_paths must start with / and must not contain \"/\": a / on the public host reopens the admin UI."
  }
}

variable "supabase_minio_persistence_size" {
  description = "Size of the Supabase MinIO PVC (S3 backend for storage-api). Grow with the bronze lake; Longhorn volumes expand online."
  type        = string
  default     = "512Mi"
}

variable "supabase_buckets" {
  description = "Storage buckets managed by the supabase-config module (REST). Keyed by bucket name."
  type = map(object({
    public             = optional(bool, false)
    file_size_limit    = optional(number)
    allowed_mime_types = optional(list(string))
  }))
  default = {}
}

variable "smtp_main_username" {
  description = "SMTP username"
  type        = string
  sensitive   = true
}

variable "smtp_main_password" {
  description = "SMTP password"
  type        = string
  sensitive   = true
}

# Per-app switches so a local unit can run one stack at a time (RAM).
# n8n is off by default in every environment: windmill covers its use cases.
variable "enable_n8n" {
  type    = bool
  default = false
}

variable "enable_mail_relay" {
  description = "Deploy the smtp-relay (Postfix) mail relay."
  type        = bool
  default     = true
}

variable "enable_supabase" {
  description = "Deploy the Supabase backend-as-a-service."
  type        = bool
  default     = true
}

variable "enable_windmill" {
  description = "Deploy Windmill workflow automation."
  type        = bool
  default     = false
}

variable "enable_litellm" {
  description = "Shared LiteLLM gateway (CI + operator LLM traffic). Public host, generated master-key auth, no admin UI."
  type        = bool
  default     = false
}

variable "enable_playwright_mcp" {
  description = "Cluster-internal Playwright MCP server; unauthenticated, so never exposed through ingress or the mesh"
  type        = bool
  default     = false
}

# Provider keys for the litellm gateway. Top-level keys in the SOPS env YAML
# (same names as darwin.yaml) land here by variable-name match. Defaults keep
# environments without them plan-safe; the module rejects empty keys when
# enable_litellm is true.
variable "opencode_api_key" {
  type      = string
  sensitive = true
  default   = ""
}

variable "zai_api_key" {
  description = "Z.ai coding plan API key for the litellm gateway (top-level SOPS env YAML key)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "alibaba_token_api_key" {
  description = "Alibaba token plan API key for the litellm gateway (top-level SOPS env YAML key)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "windmill_enable_extra" {
  description = "windmill-extra pod (LSP, debugger) and its public websocket ingress. Off by default to fit the local VM; contabo turns it on."
  type        = bool
  default     = false
}

variable "storage_class" {
  description = "Kubernetes StorageClass for stateful application PVCs (n8n, supabase, windmill)"
  type        = string
  default     = "local-path"
}

variable "n8n_persistence_size" {
  description = "Size of the n8n data PVC."
  default     = "128Mi"
}

variable "n8n_postgres_persistence_size" {
  description = "Size of the n8n PostgreSQL data PVC."
  default     = "512Mi"
}

variable "smtp_relay_persistence_size" {
  description = "Size of the Postfix relay queue PVC."
  default     = "128Mi"
}

variable "smtp_relay_storage_class" {
  description = "Kubernetes StorageClass for the Postfix relay queue PVC"
  type        = string
  default     = "local-path"
}

# Supabase app-user OAuth credentials. Populated from the SOPS-encrypted
# environment YAML (secrets/<env>.yaml) via terragrunt env.hcl
# sops_decrypt_file() — the decrypted `supabase` top-level key lands here by
# variable-name match. Never reference this variable in a non-sensitive output.
# Default keeps environments without the key (e.g. local) plan-safe; OAuth is
# enabled only when credentials are present.
variable "supabase" {
  description = "Supabase configuration from SOPS secrets (github OAuth client_id/client_secret)"
  type = object({
    github = object({
      client_id     = string
      client_secret = string
    })
  })
  sensitive = true
  default = {
    github = {
      client_id     = ""
      client_secret = ""
    }
  }
}
