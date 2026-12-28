variable "mesh_host" {
  description = "Gateway host inside the mesh zone (required: no public ingress). Served by the NetBird reverse proxy (paas layer); every LLM route still authenticates with the generated master key."
  type        = string

  validation {
    condition     = var.mesh_host != ""
    error_message = "mesh_host is required: the litellm gateway lives behind the NetBird reverse proxy, never on a public ingress."
  }
}

variable "image" {
  description = "Gateway image built from nixpkgs/litellm-gateway.nix; CI (.github/workflows/litellm-image.yml) keeps only the latest tag."
  type        = string
  default     = "ghcr.io/loic-roux-404/plateforme/litellm:latest"
}

# GHCR pull credentials for the (private) gateway package. Same credentials
# the root already uses for ghcr OCI helm registries. Empty = no pull secret
# (works only if the package is public).
variable "registry_username" {
  type    = string
  default = ""
}

variable "registry_password" {
  description = "GHCR pull password/token paired with registry_username."
  type        = string
  sensitive   = true
  default     = ""
}

variable "opencode_api_key" {
  description = "OpenCode Zen API key (top-level SOPS env YAML key, same name as darwin.yaml)"
  type        = string
  sensitive   = true
}

variable "zai_api_key" {
  description = "Z.ai coding plan API key (top-level SOPS env YAML key)"
  type        = string
  sensitive   = true
}

variable "alibaba_token_api_key" {
  description = "Alibaba token plan API key (top-level SOPS env YAML key)"
  type        = string
  sensitive   = true
}