variable "machine" {
  description = "Node identity from the cloud layer: hostname, id and IP."
  type = object({
    node_hostname = string
    node_id       = string
    node_ip       = string
  })
}

variable "object_storage" {
  description = "S3-compatible object storage credentials (Contabo prod, MinIO local) for Longhorn backups."
  type = object({
    access_key = string
    secret_key = string
    s3_url     = string
    region     = optional(string, "eu2")
  })
  sensitive = true
}

variable "github_team" {
  description = "Ops team slug admitted by Dex (GitHub org/team login)."
  type        = string
  default     = "ops-team-staging"
}

variable "github_action_client_id" {
  description = "Dex static client id used by GitHub Actions (token exchange)."
  default     = "apps-github-actions-staging"
}

variable "gandi_token" {
  description = "Gandi API token for the DNS module."
  type        = string
  nullable    = true
}

variable "paas_base_domain" {
  description = "Base domain of the platform (ingress hosts, mesh zone)."
  type        = string
  default     = "kube.test"
}

variable "additional_domains" {
  description = "Extra DNS names pointed at the node."
  type        = list(string)
  default     = []
}

variable "ssh_connection" {
  description = "SSH credentials used to deploy NixOS and fetch the kubeconfig."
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
  description = "Flake URI of the NixOS configuration to deploy (e.g. .#deploy-contabo)."
  type        = string
}

variable "nix_flake_reset" {
  description = "Flake URI of the reset/bootstrap NixOS configuration."
  type        = string
}

variable "remote_k3s_config_location" {
  description = "Path of the kubeconfig on the node."
  default     = "/etc/rancher/rke2/rke2.yaml"
}

variable "netbird_setup_key" {
  description = "SOPS-provided NetBird setup key for the node; overridden by the code-managed key when enable_mesh is true."
  type        = string
  sensitive   = true
  default     = ""
}

# MCP credentials + git email for the node (nixos/deploy.nix renders them to
# ~/.config/sops-nix/*.env). Empty default keeps older wrapper env.hcl files
# working; the node then gets empty values, not a failed sops activation.
variable "gh_token" {
  description = "GitHub PAT for the node MCP/gh auth."
  type        = string
  sensitive   = true
  default     = ""
}

variable "parrallel_api_key" {
  description = "Parallel API key for the parallel-search MCP (key spelling matches the wrapper yaml)."
  type        = string
  sensitive   = true
  default     = ""
}

variable "context7_api_key" {
  description = "Context7 API key for the context7 MCP."
  type        = string
  sensitive   = true
  default     = ""
}

variable "email" {
  description = "Git user email rendered into the node git config."
  type        = string
  sensitive   = true
  default     = ""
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
  description = "Source addresses allowed through the node's SSH gate (SOPS sshAllowlist)."
  type        = list(string)
  default     = []
}

variable "api_endpoint" {
  description = "Override for the apiserver endpoint (empty falls back to the node hostname)."
  type        = string
  default     = ""
}

