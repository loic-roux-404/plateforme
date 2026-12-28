
variable "node_address" {
  description = "SSH target host (IP or hostname) of the node to deploy."
  type        = string
}

variable "node_id" {
  description = "Node identifier (hostname); names the generated host-key/secrets files and the deploy change trigger."
  type        = string
}

variable "config" {
  description = "Extra key/values merged into the module's config output (passthrough)."
  type        = map(string)
  default     = {}
}

variable "k3s_server_addr" {
  description = "Reserved: RKE2 server address override (not referenced by the module)."
  type        = string
  default     = null
}

variable "ssh_connection" {
  description = "SSH credentials used to upload secrets and run nixos-rebuild on the node."
  type = object({
    public_key  = string
    private_key = string
    user        = string
  })
  sensitive = true
}

variable "nix_ssh_options" {
  description = "SSH options exported as NIX_SSH_OPTS for nixos-rebuild."
  type        = string
  default     = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
}

variable "nix_rebuild_arguments" {
  description = "Extra arguments appended to the nixos-rebuild command."
  type        = list(string)
  default     = ["--sudo"]
}

variable "nixos_transient_secrets" {
  description = "Runtime secrets merged into the node's secrets.yaml (SOPS-encrypted upload), alongside the generated host key."
  type        = map(string)
  default     = {}
  sensitive   = true
}

variable "nix_flake" {
  type = string

  nullable = false

  default = ".#deploy"

  description = <<-END
    Flake URI for the NixOS configuration to deploy

    The flake URI needs to be suitable for `nixos-rebuild`, meaning that you
    should not include `nixosConfigurations` in the attribute path of the flake
    URI.  For example, if your NixOS configuration were actually stored at
    `.#nixosConfigurations.machine` within your flake then the flake URI that
    `nixos-rebuild` would expect is actually `.#machine`.
    END

  validation {
    condition = length(split("#", var.nix_flake)) == 2

    error_message = "Invalid flake URI"
  }

  validation {
    condition = length(split("#", var.nix_flake)) == 2 ? split("#", var.nix_flake)[1] != "" : true

    # Note that nixos-rebuild supports empty attribute paths:
    #
    # https://github.com/NixOS/nixpkgs/blob/13645205311aa81dbc7c5adeee0382e38e52ee7c/pkgs/os-specific/linux/nixos-rebuild/nixos-rebuild.sh#L362-L367
    #
    # … but does so by attempting to guess the attribute path from the hostname.
    # We could in theory attempt to match this behavior in terraform, but it's
    # simpler to disallow this and instead require the user to specify a
    # non-empty attribute path.
    error_message = "Empty flake attribute paths not supported"
  }
}

variable "nix_flake_reset" {
  description = "Optional flake URI of the reset (bootstrap) NixOS configuration; when set, a reset deploy resource is created."
  type        = string
  default     = null
  nullable    = true
}
