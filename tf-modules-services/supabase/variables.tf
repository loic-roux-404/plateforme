variable "namespace" {
  description = "Namespace Supabase is deployed into."
  type        = string
  default     = "supabase"
}

variable "domain" {
  description = "Public hostname of the Supabase API/Studio ingress."
  type        = string
}

variable "chart_version" {
  description = "Version du Helm chart"
  type        = string
  default     = "0.8.0"
}

variable "k8s_ingress_class" {
  description = "Ingress class for the Supabase ingress."
  default     = "nginx"
}

variable "cert_manager_cluster_issuer" {
  description = "cert-manager ClusterIssuer that issues the ingress TLS certificate."
  type        = string
}

variable "public_paths" {
  description = "Supabase API paths kept on the public host (Studio stays behind the NetBird gate)"
  type        = list(string)
  default     = ["/auth/v1", "/rest/v1", "/storage/v1", "/realtime/v1", "/functions/v1"]
}

variable "smtp_host" {
  description = "SMTP host for GoTrue. Empty = noop mailer (signup autoconfirms; recovery/invite mail is not sent)."
  type        = string
  default     = ""
}

variable "smtp_port" {
  description = "SMTP port for GoTrue"
  type        = number
  default     = 587
}

variable "smtp_user" {
  description = "SMTP username"
  type        = string
}

variable "smtp_pass" {
  description = "SMTP password"
  type        = string
  sensitive   = true
}

variable "storage_class" {
  description = "StorageClass for Supabase PVCs"
  type        = string
  default     = "local-path"
}

variable "persistence_db_size" {
  description = "Size of persistentVolumeClaims for Supabase components"
  type        = string
  default     = "512Mi"
}

variable "persistence_minio_size" {
  description = "Size of persistentVolumeClaims for Supabase components"
  type        = string
  default     = "512Mi"
}

variable "persistence_size" {
  description = "Size of persistentVolumeClaims for Supabase components"
  type        = string
  default     = "256Mi"
}

variable "litellm_base_url" {
  description = "OpenAI-compatible base URL of the shared LiteLLM gateway (in-cluster Service). Empty disables the Studio AI assistant: no OPENAI_BASE_URL, empty OPENAI_API_KEY. Studio hardcodes model gpt-6-luna — the gateway must alias it."
  type        = string
  default     = ""
}

variable "litellm_api_key" {
  description = "LiteLLM master key for the Studio AI assistant (secret.dashboard.openAiApiKey). Required when litellm_base_url is set."
  type        = string
  default     = ""
  sensitive   = true
}

variable "github_oauth_enabled" {
  description = "Enable GitHub OAuth for Supabase app users via GoTrue"
  type        = bool
  default     = false
  validation {
    condition     = !var.github_oauth_enabled || (var.github_client_id != "" && var.github_client_secret != "")
    error_message = "When github_oauth_enabled is true, both github_client_id and github_client_secret must be set."
  }
}

variable "github_client_id" {
  description = "GitHub OAuth app client ID (public, not secret)"
  type        = string
  default     = ""
}

variable "github_client_secret" {
  description = "GitHub OAuth app client secret"
  type        = string
  default     = ""
  sensitive   = true
}

variable "github_redirect_allow_list" {
  description = "Extra allowed redirect origins as explicit globs (e.g. https://app.example.com/**). The module always prepends https://$${domain}/** itself."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for u in var.github_redirect_allow_list : startswith(u, "http://") || startswith(u, "https://")]) && !contains(var.github_redirect_allow_list, "*") && !contains(var.github_redirect_allow_list, "**")
    error_message = "Each github_redirect_allow_list entry must start with http:// or https:// and must not be a bare '*' or '**'."
  }
}
