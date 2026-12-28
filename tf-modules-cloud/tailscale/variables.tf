variable "tailscale_trusted_device" {
  description = "Hostname of a device to authorize in the tailnet (looked up as <name>.<tailnet>)."
  type        = string
}

variable "trusted_ssh_user" {
  description = "Reserved: SSH login user for trusted devices (not referenced by the module; Tailscale SSH uses autogroup:nonroot)."
  default     = "admin"
}

variable "tailscale_tailnet" {
  description = "Tailnet identifier used to build device FQDNs (<hostname>.<tailnet>)."
  type        = string
}

variable "node_hostname" {
  description = "Node hostname, matched against existing tailnet devices by name prefix."
  type        = string
}

variable "node_ip" {
  description = "Node's tailnet IP, used as the address output when the device is not yet present."
  type        = string
}

variable "node_id" {
  description = "Tailscale device ID, passed through as an output."
  type        = string
}

variable "tailscale_oauth_client" {
  description = "Tailscale API OAuth client (id/secret) for the provider."
  sensitive   = true
  type = object({
    id     = string
    secret = string
  })
}
