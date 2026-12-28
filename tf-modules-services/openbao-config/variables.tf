variable "mount" {
  description = "KV v2 mount created by the OpenBao server's self-init (paas layer)"
  type        = string
  default     = "platform"
}

variable "mesh_host" {
  description = "Mesh hostname of the OpenBao UI (openbao.mesh.<paas_base_domain>); the OIDC callback is built from it."
  type        = string

  validation {
    condition     = length(var.mesh_host) > 0
    error_message = "mesh_host is required: the Dex callback points at the mesh UI."
  }
}

variable "oidc_client" {
  description = "Dex static client for OpenBao (paas layer dex_clients, id 'openbao'). null = no OIDC login, userpass only."
  type = object({
    issuer        = string
    client_id     = string
    client_secret = string
  })
  sensitive = true
  default   = null
}

variable "oidc_discovery_ca_pem" {
  description = "PEM CA chain used to validate the OIDC discovery URL. Set it where the issuer's certificate is not publicly trusted (local pebble); null uses the server's system roots."
  type        = string
  default     = null
}

variable "ops_group_claim" {
  description = "Dex groups claim of the ops team, <github_organization>:<github_team name>. Only this group gets a token."
  type        = string
}

variable "entries" {
  description = "One KV entry per service under the mount: entry name -> flat map of credential fields. Values come from Terraform outputs, never literals."
  type        = map(map(string))
  sensitive   = true
  default     = {}
}
