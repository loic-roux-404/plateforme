variable "environments" {
  description = <<-EOT
    T3 Code environments keyed by a short slug. Each entry is one running
    `t3 serve` worker reached over its orchestration API (HTTP mint + WebSocket
    RPC) — no SSH. `name` is the environment name shown on every device (Nix
    owns it via programs.t3code.userSettings.environmentName; the link verifies
    the target reports it). `url` is the address peers and clients use.
    `exposure` declares how the client reaches it: `public` (a public hostname,
    e.g. the NetBird reverse-proxy name t3.mesh.<domain> — T3 classifies any
    public DNS name as public even though the mesh gate is the access control)
    or `private` (loopback, LAN or CGNAT mesh IP). The module refuses a
    declaration that contradicts the URL; it does not open a firewall or enable
    T3 Connect. Bearer sessions live in var.tokens (sensitive), keyed by the
    same slugs. `api_url` (optional) is where Terraform talks to that
    server's API when it differs from `url`: set a loopback address for the
    machine Terraform runs on (http://127.0.0.1:3773), while `url` stays the
    address PEERS use — the one a link to it points at.
  EOT
  type = map(object({
    name     = string
    url      = string
    exposure = optional(string, "public")
    api_url  = optional(string)
  }))
  validation {
    condition = alltrue([
      for _, e in var.environments :
      length(e.name) >= 1 && length(e.name) <= 64
      && contains(["public", "private"], e.exposure)
      && can(regex("^https?://[^/]+", e.url))
      && (e.api_url == null || can(regex("^https?://[^/]+", e.api_url)))
    ])
    error_message = "Each environment needs a 1-64 char name, an http(s) url, an optional http(s) api_url, and exposure public|private."
  }
  validation {
    condition = alltrue([
      for _, e in var.environments :
      e.exposure == "private" ? can(regex("^https?://(localhost|127\\.|10\\.|192\\.168\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.)", e.url)) : !can(regex("^https?://(localhost|127\\.|10\\.|192\\.168\\.|172\\.(1[6-9]|2[0-9]|3[01])\\.|100\\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\\.)", e.url))
    ])
    error_message = "exposure must match the URL: private = loopback/RFC1918/CGNAT host, public = any other hostname."
  }
}

variable "github_tokens" {
  description = <<-EOT
    GitHub personal access token per environment slug, for T3's source-control
    integration (pull requests, issues). Written through server.updateSettings;
    the server keeps it in its secret store and redacts reads, so Terraform can
    only check presence, not drift of the value. The environment's bearer
    session needs the settings:write scope. Keys must be environment slugs;
    the empty default manages no token.
  EOT
  type        = map(string)
  sensitive   = true
  default     = {}
  validation {
    condition = alltrue([
      for k, t in var.github_tokens : contains(keys(var.environments), k) && length(t) > 0
    ])
    error_message = "github_tokens keys must be environment slugs and values non-empty tokens."
  }
}

variable "tokens" {
  description = <<-EOT
    Bearer session per environment slug (scopes access:read, access:write,
    orchestration:read, plus settings:write when github_tokens is set) —
    long-lived, unlike one-time pairing codes. Node:
    the network layer output t3_terraform_token, issued by the node's Nix
    activation and read back over the deploy SSH. Mac: issued ON the Mac
    (t3 auth session issue ... --label terraform --token-only), wrapper SOPS.
  EOT
  type        = map(string)
  sensitive   = true
  validation {
    condition = alltrue([
      for k, e in var.environments : contains(keys(var.tokens), k) && length(var.tokens[k]) > 0
    ])
    error_message = "Every environment needs a non-empty bearer token in var.tokens."
  }
}

variable "machine_links" {
  description = <<-EOT
    Environment-to-machine links keyed by a short slug. `source` holds the
    outbound link; `target` is linked to. `direction` selects which edges are
    created: `outbound` (source -> target only), `inbound` (target -> source
    only, the reverse link) or `bidirectional` (both, two independent links).
    Access is per direction: `outbound_access` is what the source's agents may
    do on the target, `inbound_access` what the target's agents may do on the
    source. Each receiving side grants exactly that level through the pairing
    code minted on it, capped by var.inbound_ceilings — a peer absent from that
    map is refused, never auto-approved. Levels: read-only, approval-required,
    auto-accept-edits, auto, full-access.
  EOT
  type = map(object({
    source          = string
    target          = string
    direction       = optional(string, "bidirectional")
    outbound_access = optional(string, "full-access")
    inbound_access  = optional(string, "full-access")
  }))
  default = {}
  validation {
    condition = alltrue([
      for _, l in var.machine_links :
      contains(["outbound", "inbound", "bidirectional"], l.direction)
      && contains(["read-only", "approval-required", "auto-accept-edits", "auto", "full-access"], l.outbound_access)
      && contains(["read-only", "approval-required", "auto-accept-edits", "auto", "full-access"], l.inbound_access)
    ])
    error_message = "direction must be outbound|inbound|bidirectional; access levels must be read-only|approval-required|auto-accept-edits|auto|full-access."
  }
  validation {
    condition = alltrue([
      for _, l in var.machine_links :
      l.source != l.target
      && contains(keys(var.environments), l.source)
      && contains(keys(var.environments), l.target)
    ])
    error_message = "machine_links source and target must be distinct keys of var.environments."
  }
}

variable "inbound_ceilings" {
  description = <<-EOT
    Inbound acceptance allowlist, keyed by environment slug: which peers may
    link INTO it (by environment NAME, as shown on every device) and the
    highest access each is granted. Replaces the old paas.t3.acceptInbound
    Nix allowlist: the mint now runs over the target's API, so the ceiling is
    enforced here at plan time. The empty default refuses every inbound link.
  EOT
  type        = map(map(string))
  default     = {}
  validation {
    condition = alltrue([
      for k, peers in var.inbound_ceilings :
      contains(keys(var.environments), k)
      && alltrue([for _, ceiling in peers : contains(["read-only", "approval-required", "auto-accept-edits", "auto", "full-access"], ceiling)])
    ])
    error_message = "inbound_ceilings keys must be environment slugs; values must be access levels."
  }
}

variable "github_orgs" {
  description = <<-EOT
    GitHub accounts (organization or user) whose repositories become T3
    projects on EVERY environment, via the nested t3-projects module. The
    activation switch: the empty default creates nothing. When set,
    github_token must be present and workspace_roots must cover every
    environment slug.
  EOT
  type        = list(string)
  default     = []
  validation {
    condition = length(var.github_orgs) == 0 || (
      var.github_token != ""
      && alltrue([for k in keys(var.environments) : contains(keys(var.workspace_roots), k)])
    )
    error_message = "github_orgs needs github_token and a workspace_roots entry for every environment."
  }
}

variable "github_token" {
  description = "GitHub PAT for enumerating the org repositories (github provider data source). The same operator PAT the wrapper already keeps as gh_token; distinct from github_tokens, which writes each server's source-control token."
  type        = string
  sensitive   = true
  default     = ""
}

variable "workspace_roots" {
  description = "Absolute checkout root per environment slug: each repository lands at <root>/<owner>/<repo> on that machine (desktop ~/github.com, node /home/admin/github.com)."
  type        = map(string)
  default     = {}
}

variable "ignored_repos" {
  description = "Repository full names (owner/name) the org fan-out skips."
  type        = list(string)
  default     = []
}

variable "path_overrides" {
  description = "Repository full name -> relative path under the workspace root, for checkouts whose directory differs from the GitHub name (renamed repos). Applies on every environment."
  type        = map(string)
  default     = {}
}

variable "force_relink" {
  description = "Re-mint and re-link every edge even when an unexpired link with the same access already exists. Use after a peer revoked the session or to renew before the 30-day inactivity expiry."
  type        = bool
  default     = false
}