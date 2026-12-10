variable "dex_namespace" {
  default = "dex"
}

variable "k8s_ingress_class" {
  type    = string
  default = "nginx"
}

variable "dex_hostname" {
  default = "dex.kube.test"
}

variable "n8n_subdomain" {
  default = "n8n"
}

variable "paas_base_domain" {
  default = "kube.test"
}

variable "k3s_endpoint" {
  type = string
}

variable "k3s_port" {
  default = "6443"
}

variable "k3s_node_name" {
  type = string
}

variable "github_organization" {
  default = "org-404"
}

variable "github_apps_team" {
  default = "apps-team-staging"
}

variable "k3s_config" {
  sensitive = true
  type = object({
    cluster_ca_certificate = string
    client_certificate     = string
    client_key             = string
  })
}

variable "cert_manager_cluster_issuer" {
  type = string
}

variable "github_token" {
  type = string
}

variable "github_username" {
  type = string
}

variable "admin_ingress_annotations" {
  description = "Gate annotations of every admin UI Ingress: the NetBird mesh source-range allowlist. It is the only gate on the admin UIs (oauth2-proxy was removed)."
  type        = map(string)
  # Required on purpose: it arrives from the paas layer's outputs. An apps
  # apply against a paas state that predates the rename must fail loudly
  # instead of rendering the admin Ingresses with no gate at all.
}

variable "enable_mesh" {
  description = "Move the admin UIs to <app>.mesh.<paas_base_domain> behind the mesh allowlist (arrives from the paas layer output)."
  type        = bool
  default     = false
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

# Per-app switches so a local unit can run one stack at a time (RAM);
# contabo keeps every app enabled by default.
variable "enable_n8n" {
  type    = bool
  default = true
}

variable "enable_mail_relay" {
  type    = bool
  default = true
}

variable "enable_supabase" {
  type    = bool
  default = true
}

variable "enable_appsmith" {
  type    = bool
  default = true
}

variable "appsmith_mongodb_replica_count" {
  description = "MongoDB nodes for appsmith: 1 = standalone (local dev), 3 = replicaset"
  type        = number
  default     = 3
}

variable "storage_class" {
  description = "Kubernetes StorageClass for stateful application PVCs (n8n, supabase, appsmith)"
  type        = string
  default     = "local-path"
}

variable "n8n_persistence_size" {
  default = "128Mi"
}

variable "n8n_postgres_persistence_size" {
  default = "512Mi"
}

variable "smtp_relay_persistence_size" {
  default = "128Mi"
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
