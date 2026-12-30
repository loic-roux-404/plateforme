# T3 Code peer links as native Terraform resources (terraform-provider-t3,
# tf-providers/t3). Create mints a one-time pairing code on the TARGET over
# HTTP (POST /api/auth/pairing-token, bearer access:write) and links from the
# SOURCE over the WebSocket orchestration RPC (peerLinks.link). Read refreshes
# via peerLinks.list; Delete unlinks and ends the session at the peer. No SSH,
# no remote CLI: both calls use the mesh URLs and per-machine bearer sessions.
# Pairing codes are minted inside one apply, consumed immediately and never
# enter the configuration, the state or the logs.
provider "t3" {
  environments = {
    for k, e in var.environments : k => {
      url     = e.url
      api_url = e.api_url
      token   = var.tokens[k]
    }
  }
}

locals {
  # One directed edge per link direction. bidirectional is two independent
  # links (T3 links are one-way and do not chain), each with its own access.
  edges = merge([
    for key, l in var.machine_links : {
      for dir in(l.direction == "bidirectional" ? ["outbound", "inbound"] : [l.direction]) :
      "${key}/${dir}" => {
        link      = key
        direction = dir
        source    = dir == "outbound" ? l.source : l.target
        target    = dir == "outbound" ? l.target : l.source
        access    = dir == "outbound" ? l.outbound_access : l.inbound_access
      }
    }
  ]...)

  access_rank = {
    "read-only"         = 0
    "approval-required" = 1
    "auto-accept-edits" = 2
    "auto"              = 3
    "full-access"       = 4
  }
}

# GitHub token for T3's source-control integration (pull requests, issues).
# The server stores it in its secret store (redacted on read); the bearer
# session needs settings:write. Empty map = no token managed.
resource "t3_github_token" "github" {
  # Keys only: for_each cannot carry the sensitive token values; indexing the
  # map keeps each token sensitive.
  for_each    = toset(nonsensitive(keys(var.github_tokens)))
  environment = each.key
  token       = var.github_tokens[each.key]
}

# GitHub account list for the org-repo fan-out (t3-projects). The github
# provider only enumerates repositories (data source); empty token = the
# module stays inactive and the provider is never called.
provider "github" {
  token = var.github_token
}

# Organization repositories as projects on every environment. github_orgs
# is the activation switch: the empty default creates nothing.
module "projects" {
  source = "../t3-projects"
  count  = length(var.github_orgs) > 0 ? 1 : 0

  github_orgs     = var.github_orgs
  workspace_roots = var.workspace_roots
  ignored_repos   = var.ignored_repos
  path_overrides  = var.path_overrides
}

resource "t3_peer_link" "edge" {
  for_each = local.edges

  source         = each.value.source
  target         = each.value.target
  access         = each.value.access
  expected_label = var.environments[each.value.target].name
  force_relink   = var.force_relink

  lifecycle {
    # Inbound acceptance is an explicit allowlist, not auto-approval: the
    # target must list the source (by environment name) and the granted
    # access must not exceed its ceiling. Enforced at plan time — the API
    # mint itself does not read any allowlist.
    precondition {
      condition = (
        contains(keys(try(var.inbound_ceilings[each.value.target], {})), var.environments[each.value.source].name)
        && try(local.access_rank[each.value.access] <= local.access_rank[var.inbound_ceilings[each.value.target][var.environments[each.value.source].name]], false)
      )
      error_message = "Inbound link refused: '${var.environments[each.value.source].name}' is absent from inbound_ceilings['${each.value.target}'] or requests access above its ceiling."
    }
  }
}