variable "dex_namespace" {
  description = "Namespace Dex is installed into."
  default     = "dex"
}

variable "dex_hostname" {
  description = "Hostname for DEX"
  type        = string
}

variable "github_client_id" {
  description = "GitHub client ID for DEX"
  type        = string
}

variable "github_client_secret" {
  description = "GitHub client secret for DEX"
  type        = string
}

variable "static_clients" {
  description = "Dex static OIDC clients (id, redirectURIs, name, secret, public) rendered into the Dex config."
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

variable "dex_github_orgs" {
  description = "Github Orgs for Dex OIDC Connector"
  type = list(object({
    name  = string
    teams = list(string)
  }))
  default = []
}

variable "k8s_ingress_class" {
  description = "ingress class"
  type        = string
  default     = "nginx"
}

variable "cert_manager_cluster_issuer" {
  description = "value of the cert-manager cluster issuer"
}

variable "dex_extra_volume_mounts" {
  description = "Extra volumeMounts for the Dex container (paired with dex_extra_volumes)."
  type = list(object({
    name      = string
    mountPath = string
    readOnly  = bool
  }))
}

variable "dex_extra_volumes" {
  description = "Extra configMap-backed volumes for the Dex pod (paired with dex_extra_volume_mounts)."
  type = list(object({
    name = string
    configMap = object({
      name = string
    })
  }))
}

variable "enable_github_connector" {
  type        = bool
  default     = true
  description = "Render the GitHub identity-provider connector. Local env disables it (no real org behind the wrapper); static clients + the github-actions oidc connector stay."
}
