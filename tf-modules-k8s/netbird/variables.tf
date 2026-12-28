variable "enabled" {
  description = "Create the NetBird account resources and the BYOP proxy pod. The caller keeps the enable_mesh gate and the API-token validation; the netbird/restful providers are configured at the root."
  type        = bool
}

variable "base_domain" {
  description = "PaaS base domain: the mesh zone is mesh.<base_domain>, the proxy token is named byop-<base_domain>."
  type        = string
}

variable "admin_services" {
  description = <<-EOT
    Admin surfaces to front as NetBird-Only reverse-proxy services, keyed by
    subdomain. host/port is the direct upstream (ClusterIP DNS name or the
    node's flannel.1 address); ui_port adds a /pairing/ target with prefix
    stripping (cluster or peer target alike — the mint page runs on the
    upstream machine itself). peer instead targets a machine running the
    NetBird client (an operator desktop) by peer name, through the proxy's
    embedded NetBird client; host is then unused. access picks the gate: "all" = built-in All
    group (any mesh peer), "ops_ci" = ops + ci groups, "ops" = ops only
    (node-hosted upstreams).
  EOT
  type = map(object({
    host    = optional(string)
    port    = number
    ui_port = optional(number)
    access  = optional(string, "ops_ci")
    peer    = optional(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for s in values(var.admin_services) : contains(["all", "ops_ci", "ops"], s.access)])
    error_message = "admin_services access must be one of: all, ops_ci, ops."
  }

  validation {
    condition     = alltrue([for s in values(var.admin_services) : s.peer != null || s.host != null])
    error_message = "each admin_services entry needs either host (direct upstream) or peer (NetBird client machine)."
  }
}

variable "ops_group" {
  description = "NetBird group of operator peers: mesh-zone distribution and reverse-proxy access group."
  type        = string
  default     = "ops"
}

variable "ci_group" {
  description = "Existing NetBird group assigned to peers created by the CI setup key."
  type        = string
  default     = "ci"
}

variable "ops_peers" {
  description = "Peer ids managed into the ops group (escape hatch for peers whose name is not unique). Prefer ops_peer_names; CI peers join ci via the setup key."
  type        = list(string)
  default     = []
}

variable "ops_peer_names" {
  description = <<-EOT
    Machine names (NetBird peer name = OS hostname by default) resolved to
    peer ids at plan time and managed into the ops group. Each name must
    match exactly one peer: 0 = device not enrolled or renamed, >1 = stale
    duplicate peers from a reinstall (clean the dashboard). A hostname
    change breaks the lookup — update the list.
  EOT
  type        = list(string)
  default     = []
}

variable "ci_rotation_hours" {
  description = "Rotate the CI setup key on the next apply after this many hours. Must stay below ci_key_lifetime_hours."
  type        = number
  default     = 12

  validation {
    condition     = var.ci_rotation_hours >= 1 && var.ci_rotation_hours < var.ci_key_lifetime_hours
    error_message = "ci_rotation_hours must be at least 1 and below ci_key_lifetime_hours."
  }
}

# The CI apply joins the mesh with this key before it can run the paas layer
# that rotates it, so once the key has expired only a local targeted rotation
# renews it. With a 24-hour key that locked CI out after one quiet day.
variable "ci_key_lifetime_hours" {
  description = "Lifetime of the CI setup key. A CI apply needs the key to join the mesh, so it must outlive ci_rotation_hours by enough that a run is never blocked on an expired key."
  type        = number
  default     = 24

  validation {
    condition     = var.ci_key_lifetime_hours >= 24
    error_message = "ci_key_lifetime_hours must be at least 24 (the shortest lifetime NetBird accepts for a reusable key)."
  }
}

variable "node_hostname" {
  description = "OS hostname of the node = its NetBird peer name (kube.mesh A record lookup)."
  type        = string
}

variable "issuer_name" {
  description = "cert-manager ClusterIssuer that issues the proxy certificate. Passing the cert-manager module output also orders the certificate behind the issuer install."
  type        = string
}