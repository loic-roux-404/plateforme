variable "machine" {
  type = object({
    node_hostname = string
    node_id       = string
  node_ip = string })
}

variable "object_storage" {
  type = object({
    access_key = string
    secret_key = string
    s3_url     = string
    region     = optional(string, "eu2")
  })
  sensitive = true
}

variable "github_team" {
  type    = string
  default = "ops-team-staging"
}

variable "github_action_client_id" {
  default = "apps-github-actions-staging"
}

variable "gandi_token" {
  type     = string
  nullable = true
}

variable "paas_base_domain" {
  type    = string
  default = "kube.test"
}

variable "additional_domains" {
  type    = list(string)
  default = []
}

variable "ssh_connection" {
  type = object({
    user        = string
    public_key  = string
    private_key = string
  })
  default = {
    private_key = "~/.ssh/id_ed25519"
    public_key  = "~/.ssh/id_ed25519.pub"
    user        = "admin"
  }
  sensitive = true
}

variable "nix_flake" {
  type = string
}

variable "nix_flake_reset" {
  type = string
}

variable "remote_k3s_config_location" {
  default = "/etc/rancher/rke2/rke2.yaml"
}

variable "netbird_setup_key" {
  type      = string
  sensitive = true
  default   = ""
}

variable "enable_mesh" {
  description = "Create a code-managed reusable NetBird setup key for the node (overrides the SOPS netbird_setup_key, which can expire silently)"
  type        = bool
  default     = false
}

variable "netbird_api_token" {
  description = "NetBird Management API PAT — only used to create the node setup key when enable_mesh is true"
  type        = string
  sensitive   = true
  default     = ""
}

variable "ssh_allowlist" {
  type    = list(string)
  default = []
}

variable "api_endpoint" {
  type    = string
  default = ""
}

