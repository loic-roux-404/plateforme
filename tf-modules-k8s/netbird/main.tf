# NetBird account configuration + BYOP reverse proxy: mesh DNS zone, ops
# group, ephemeral CI setup key, proxy token/pod and one NetBird-Only
# service per admin surface. The netbird/restful providers are configured
# at the root (module-local providers forbid count/for_each).

locals {
  mesh_domain = "mesh.${var.base_domain}"

  # Gate class per service: group ids resolved here, the catalog (which app
  # gets which gate) stays at the composition layer.
  service_groups = {
    for name, s in var.admin_services : name => tolist(
      s.access == "all" ? [data.netbird_group.all[0].id] :
      s.access == "ops" ? [netbird_group.ops[0].id] :
      [netbird_group.ops[0].id, data.netbird_group.ci[0].id]
    )
  }

  # Peer-targeted services: the upstream is a machine running the NetBird
  # client (an operator desktop), resolved by name like ops_peer_names.
  peer_services = { for name, s in var.admin_services : name => s.peer if s.peer != null }

  # The existing t3/mac hosts carry both backends. Longest-prefix routing
  # sends /pairing/ to the mint page and everything else to T3 Code. No new
  # hostname or certificate SAN is needed. The UI target strips its matched
  # prefix. A Proxy Cluster target (direct_upstream) dials the proxy's OWN
  # host network stack and has no route into the mesh, so it cannot serve a
  # mesh peer; a peer target goes through the proxy's embedded NetBird client
  # instead, and needs no access policy (a service reaches its target through
  # the proxy's own tunnel). Peer services get the same /pairing/ split as
  # cluster ones: the mint page runs on the peer itself (each environment
  # mints its own client codes; the CLI is local to that machine).
  admin_targets = {
    for name, s in var.admin_services : name => concat(
      s.peer == null ? [] : [{
        target_type = "peer"
        target_id   = try(data.netbird_peer.service_peer[name].id, null)
        protocol    = "http"
        port        = s.port
        enabled     = true
        path        = "/"
        options = {
          path_rewrite = "preserve"
        }
      }],
      s.peer != null ? [] : [{
        target_type = "cluster"
        target_id   = local.mesh_domain
        protocol    = "http"
        host        = s.host
        port        = s.port
        enabled     = true
        path        = "/"
        options = {
          direct_upstream = true
          path_rewrite    = "preserve"
        }
      }],
      s.peer != null || s.ui_port == null ? [] : [{
        target_type = "cluster"
        target_id   = local.mesh_domain
        protocol    = "http"
        host        = s.host
        port        = s.ui_port
        enabled     = true
        path        = "/pairing/"
        options = {
          direct_upstream = true
        }
      }],
      s.peer == null || s.ui_port == null ? [] : [{
        target_type = "peer"
        target_id   = try(data.netbird_peer.service_peer[name].id, null)
        protocol    = "http"
        port        = s.ui_port
        enabled     = true
        path        = "/pairing/"
        # No path_rewrite: default strips the matched prefix, like the
        # cluster UI target (the Flask app serves from its root).
        options = {}
      }]
    )
  }
}

data "netbird_group" "ci" {
  count = var.enabled ? 1 : 0
  name  = var.ci_group
}

# Built-in group: every peer in the account, cannot be modified or removed.
# Access group for mesh_wide services (windmill, supabase): mesh connection
# is the only gate, no ops/ci membership.
data "netbird_group" "all" {
  count = var.enabled ? 1 : 0
  name  = "All"
}

resource "time_rotating" "netbird_ci_key" {
  count = var.enabled ? 1 : 0

  rotation_hours = var.ci_rotation_hours
}

resource "netbird_setup_key" "ci" {
  count = var.enabled ? 1 : 0

  # The timestamp changes on rotation, forcing a new key and a fresh GitHub secret.
  name        = "github-actions-${time_rotating.netbird_ci_key[0].unix}"
  type        = "reusable"
  ephemeral   = true
  revoked     = false
  auto_groups = [data.netbird_group.ci[0].id]
  # Must outlive the rotation interval by a wide margin: a CI apply joins the
  # mesh with this key, so an expired key cannot be rotated from CI.
  expiry_seconds = var.ci_key_lifetime_hours * 3600
  usage_limit    = 100
}

# NetBird-Only reverse-proxy path. The zone distributes mesh DNS to ops/ci
# peers; the proxy supplies the private records for its built-in domains
# ({sub}.{NB_PROXY_DOMAIN}). kube.mesh keeps its A record (kubectl path).
# If a hand-made zone or ops group exists (prod), import it instead of
# creating. Operator devices are code-managed into ops by name
# (ops_peer_names) or id (ops_peers); CI peers join ci via the setup key.
# Name-based membership: the provider resolves each machine name to its
# peer id at plan time (same lookup as the node peer below). one() yields
# null on 0 or >1 matches; the precondition turns that into a loud error.
data "netbird_peers" "ops" {
  for_each = var.enabled ? toset(var.ops_peer_names) : toset([])
  name     = each.key
}

resource "netbird_group" "ops" {
  count = var.enabled ? 1 : 0
  name  = var.ops_group
  # Code-managed peer membership (NetBird Cloud has no GitHub IdP group
  # sync): operator devices by name or explicit id. CI peers join ci via
  # the setup key instead.
  peers = compact(concat(var.ops_peers, [for d in data.netbird_peers.ops : one(try(d.ids, []))]))

  lifecycle {
    precondition {
      condition     = alltrue([for d in data.netbird_peers.ops : length(try(d.ids, [])) == 1])
      error_message = "each ops_peer_names entry must match exactly one peer: 0 = not enrolled or renamed, >1 = stale duplicate peers from a reinstall (clean the dashboard)."
    }
  }
}

# BYOP proxy token, created with the PAT. restful_operation (not
# restful_resource): plain_token exists only in the POST response, and
# restful_resource always reads back after create/update — the list model
# has no plain_token, so the value would be lost. The operation never
# reads back, so the token stays in state. Rotation: taint this resource.
# First apply on a fresh state: -target=module.netbird.restful_operation.proxy_token
# first (sensitive_output is a dynamic type; attribute access fails while
# unknown), then the full apply.
resource "restful_operation" "proxy_token" {
  count = var.enabled ? 1 : 0

  path   = "/api/reverse-proxies/proxy-tokens"
  method = "POST"
  body = {
    name       = "byop-${var.base_domain}"
    expires_in = 0
  }
  id_builder           = "$(body.id)"
  delete_method        = "DELETE"
  delete_path          = "/api/reverse-proxies/proxy-tokens/$(body.id)"
  use_sensitive_output = true
}

resource "netbird_dns_zone" "mesh" {
  count   = var.enabled ? 1 : 0
  name    = local.mesh_domain
  domain  = local.mesh_domain
  enabled = true
  # All: mesh_wide services must resolve for every mesh peer, not only
  # ops/ci. Resolution is not access — each service still checks its groups.
  distribution_groups = [netbird_group.ops[0].id, data.netbird_group.ci[0].id, data.netbird_group.all[0].id]
}

# kube.mesh A record (kubectl path): the proxy serves only its built-in
# {sub}.{zone} service domains, so the node's record must live in the zone.
# The node peer is matched by name (NetBird defaults it to the OS hostname).
data "netbird_peers" "node" {
  count = var.enabled ? 1 : 0
  name  = var.node_hostname
}

# the plural data source returns ids only (ip stays null); the singular
# one resolves the peer's mesh IP. Before node enrolment (and on a destroy
# with no peer) ids is null — gate the chain instead of indexing null.
# Phase order: enrol the node (network layer + wt0 login) BEFORE paas apply.
locals {
  node_peer_id = var.enabled ? try(data.netbird_peers.node[0].ids[0], null) : null
}

data "netbird_peer" "node" {
  count = local.node_peer_id != null ? 1 : 0
  id    = local.node_peer_id
}

resource "netbird_dns_record" "kube" {
  count   = length(data.netbird_peer.node) > 0 ? 1 : 0
  zone_id = netbird_dns_zone.mesh[0].id
  # the API wants the FQDN, not the relative label ("record name does not
  # belong to zone" otherwise)
  name    = "kube.${local.mesh_domain}"
  type    = "A"
  content = data.netbird_peer.node[0].ip
  ttl     = 300
}

# node.mesh A record: the node's generic mesh name (SSH, direct peer access),
# next to the service-specific kube record above.
resource "netbird_dns_record" "node" {
  count   = length(data.netbird_peer.node) > 0 ? 1 : 0
  zone_id = netbird_dns_zone.mesh[0].id
  name    = "node.${local.mesh_domain}"
  type    = "A"
  content = data.netbird_peer.node[0].ip
  ttl     = 300
}

module "netbird_proxy" {
  count                 = var.enabled ? 1 : 0
  source                = "../netbird-proxy"
  proxy_token           = restful_operation.proxy_token[0].sensitive_output.plain_token
  domain                = local.mesh_domain
  certificate_dns_names = [for name in keys(var.admin_services) : "${name}.${local.mesh_domain}"]
  issuer_name           = var.issuer_name
}

# The account cluster only exists once the BYOP proxy has connected; the
# depends_on defers this read to apply time on a fresh state.
data "netbird_reverse_proxy_clusters" "mesh" {
  count      = var.enabled ? 1 : 0
  depends_on = [module.netbird_proxy]
}

# One NetBird-Only service per admin UI or node-hosted upstream. private=true
# + access_groups is the gate (the API auto-generates the ACL policy to the
# proxy peer); the target is the account cluster itself with direct_upstream,
# so the in-cluster proxy dials the ClusterIP Service over cluster DNS, or
# the node's flannel.1 address. The netbird provider cannot express
# private/access_groups (0.0.11 and main) — hence restful.
# access_groups is required when private=true: mesh_wide services use the
# built-in All group (any connected peer) instead of ops/ci. Node-hosted
# upstreams follow their catalog access (the T3 worker is mesh-wide by default
# so every peer can share claude sessions; see tf-root-paas t3_mesh_wide).
# Peer-targeted upstreams: resolve the machine name to its peer id at plan
# time, same lookup as the ops peers and the node peer above. one() yields
# null on 0 or >1 matches; the precondition below turns that into a loud error.
data "netbird_peers" "service_peer" {
  for_each = var.enabled ? local.peer_services : {}
  name     = each.value
}

data "netbird_peer" "service_peer" {
  for_each = { for name, d in data.netbird_peers.service_peer : name => d if length(try(d.ids, [])) == 1 }
  id       = one(try(each.value.ids, []))
}

resource "restful_resource" "admin_service" {
  for_each = var.enabled ? var.admin_services : {}

  path      = "/api/reverse-proxies/services"
  read_path = "/api/reverse-proxies/services/$(body.id)"

  body = {
    name              = each.key
    domain            = "${each.key}.${local.mesh_domain}"
    mode              = "http"
    enabled           = true
    private           = true
    access_groups     = local.service_groups[each.key]
    pass_host_header  = true
    rewrite_redirects = true
    targets           = local.admin_targets[each.key]
  }

  lifecycle {
    precondition {
      condition     = contains([for c in data.netbird_reverse_proxy_clusters.mesh[0].clusters : c.address], local.mesh_domain)
      error_message = "The BYOP account cluster ${local.mesh_domain} is not registered: check the netbird-proxy pod (token, NB_PROXY_DOMAIN, management connection)."
    }

    precondition {
      condition     = alltrue([for d in data.netbird_peers.service_peer : length(try(d.ids, [])) == 1])
      error_message = "each admin_services peer must match exactly one NetBird peer: 0 = not enrolled or renamed, >1 = stale duplicate peers from a reinstall (clean the dashboard)."
    }
  }
}