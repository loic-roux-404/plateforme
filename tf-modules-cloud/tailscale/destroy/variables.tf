variable "tailscale_tailnet" {
  description = "Tailnet identifier passed to the device-cleanup script."
  type        = string
}

variable "node_hostname" {
  description = "Hostname of the tailnet device to delete on destroy."
  type        = string
}

variable "tailscale_oauth_client" {
  description = "Tailscale API OAuth client (id/secret) used by the cleanup script."
  sensitive   = true
  type = object({
    id     = string
    secret = string
  })
}
