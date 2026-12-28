
variable "paas_base_domain" {
  description = "Base domain of the platform (ingress hosts, mesh zone)."
  default     = "kube.test"
}

variable "cert_manager_letsencrypt_env" {
  description = "ACME environment selector: local (pebble), staging or prod."
  default     = "local"
}

variable "cert_manager_namespace" {
  description = "Namespace cert-manager is installed into."
  default     = "cert-manager"
}

variable "cert_manager_email" {
  description = "Email for the Let's Encrypt ACME account."
  type        = string
  default     = ""
}

variable "dex_namespace" {
  description = "Namespace Dex is installed into."
  default     = "dex"
}

variable "github_token" {
  description = "GitHub API token for the org integration; empty when enable_github_integration is false (local)."
  sensitive   = true
  type        = string
  # empty when enable_github_integration = false (local)
  default = ""
}

variable "github_client_id" {
  description = "GitHub OAuth app client id for the Dex GitHub connector."
  type        = string
  default     = ""
}

variable "github_client_secret" {
  description = "GitHub OAuth app client secret for the Dex GitHub connector."
  type        = string
  default     = ""
}

variable "github_action_client_id" {
  description = "Dex static client id used by GitHub Actions (token exchange)."
  default     = "apps-github-actions-staging"
}

variable "github_organization" {
  description = "GitHub organization managed by the integration."
  type        = string
  default     = "org-404"
}

variable "github_team" {
  description = "Ops team slug admitted by Dex and mapped to the ops group."
  type        = string
  default     = "ops-team-staging"
}

variable "github_apps_team" {
  description = "Apps team slug admitted by Dex (apps workspace)."
  default     = "apps-team-staging"
}

variable "repo_variables_prefix" {
  description = "Prefix for published repo variable names (separates staging/prod)."
  default     = "staging_"
}

variable "k3s_endpoint" {
  description = "Apiserver endpoint (host) of the cluster."
  type        = string
}

variable "k3s_port" {
  description = "Apiserver port."
  default     = "6443"
}

variable "k3s_node_name" {
  description = "Name of the node in the cluster."
  type        = string
}

variable "node_hostname" {
  description = "OS hostname of the node = its NetBird peer name (kube.mesh A record lookup)"
  type        = string
  default     = "nixos"
}

variable "enable_t3_worker" {
  description = "Front the node's T3 Code worker (nixos/t3code.nix) as the NetBird-Only service t3.<mesh domain>. Leave off where no worker is deployed."
  type        = bool
  default     = false
}

variable "t3_mesh_wide" {
  description = "Gate the node T3 worker (and its /pairing/ page) with the built-in All group (any connected mesh peer) instead of ops-only. On: every peer can reach the UI, pair, and share claude sessions; NetBird identity is the only gate. Off: ops-only."
  type        = bool
  default     = true
}

variable "enable_t3_desktop" {
  description = "Front an operator desktop's T3 Code worker (nixos-darwin/t3code.nix) as the NetBird-Only service mac.<mesh domain>, ops-only. The desktop is a mesh peer, so the proxy targets it by peer, not as a direct upstream. T3 refuses plain-http environment links off-loopback, so this HTTPS front is what lets the node link back to the desktop."
  type        = bool
  default     = false
}

variable "t3_desktop_peer" {
  description = "NetBird peer name (the machine's hostname, e.g. Windows-8-Phone.local) of the desktop T3 worker. Resolved to a peer id at plan time; must match exactly one peer."
  type        = string
  default     = ""

  validation {
    condition     = !var.enable_t3_desktop || length(var.t3_desktop_peer) > 0
    error_message = "t3_desktop_peer is required when enable_t3_desktop is true."
  }
}

variable "node_pod_ip" {
  description = "Node's flannel.1 address: the reverse proxy's direct upstream for node-hosted services"
  type        = string
  default     = "10.42.1.0"

  validation {
    condition     = can(cidrhost("${var.node_pod_ip}/32", 0))
    error_message = "node_pod_ip must be an IPv4 address."
  }
}

variable "k3s_config" {
  description = "Cluster CA and client certificate/key from the network layer (Kubernetes provider auth)."
  sensitive   = true
  type = object({
    cluster_ca_certificate = string
    client_certificate     = string
    client_key             = string
  })
}

variable "k8s_ingress_class" {
  default     = "nginx"
  description = "ingress class"
}

variable "letsencrypt_envs" {
  description = "Letsencrypt Envs for staging and production"
  type = object({
    staging = string
    prod    = string
  })
  default = {
    prod    = "https://acme-v02.api.letsencrypt.org/directory"
    staging = "https://acme-staging-v02.api.letsencrypt.org/directory"
  }
}

variable "letsencrypt_envs_ca_certs" {
  description = "Letsencrypt Envs CA Certs for staging and production"
  type = object({
    staging = string
    prod    = string
  })
  default = {
    staging = "https://letsencrypt.org/certs/staging/letsencrypt-stg-root-x1.pem"
    prod    = ""
  }
}

variable "services_subdomains" {
  description = "Subdomains reserved for platform services (DNS/ingress)."
  default = [
    "n8n",
    "grafana",
    "loki",
    "promtail",
    "prometheus",
    "karma",
    "supabase"
  ]
}

variable "ci_authorized_namespaces" {
  type        = list(string)
  description = "List of namespaces that CI can access for deploying applications. These namespaces should be created beforehand."
  default     = ["default"]
}

variable "arc_namespace" {
  type        = string
  default     = "arc-systems"
  description = "Namespace where the GitHub Actions Runner Controller (ARC) is installed by CI."
}

variable "object_storage" {
  type = object({
    access_key = string
    secret_key = string
    s3_url     = string
    region     = optional(string, "eu2")
  })
  sensitive   = true
  description = "S3-compatible object storage credentials (Contabo on prod, MinIO on local)"
  default = {
    access_key = "minioadmin"
    secret_key = "minioadmin"
    s3_url     = "http://localhost:9000"
    region     = "eu2"
  }
}

variable "bucket_prefix" {
  type        = string
  description = "Prefix for per-repo S3 bucket names (must be globally unique on Contabo)"
  default     = "paas"
}

variable "enable_github_integration" {
  type        = bool
  description = <<-EOT
    Manage the GitHub org (teams, repo variables/secrets, per-repo buckets,
    dex github connector). Prod (contabo) keeps it on. Local must disable it:
    the wrapper points at the same real org, and an unprefixed local apply
    would clobber prod repo secrets/variables. github_* inputs are ignored
    when false (dex serves static clients only).
  EOT
  default     = true
}

variable "enable_dex" {
  type        = bool
  default     = true
  description = <<-EOT
    Dex is the only kube login method, for people (GitHub teams) and CI (token
    exchange). It must stay enabled; the ServiceAccount token and
    admin-certificate login paths were removed on purpose. It does not gate the
    admin UIs: they rely on the NetBird reverse proxy (enable_mesh).
  EOT

  validation {
    condition     = var.enable_dex
    error_message = "Dex is the only kube login method and must remain enabled."
  }
}

variable "enable_mesh" {
  type        = bool
  default     = false
  description = <<-EOT
    Admin UIs (longhorn here, n8n/supabase/windmill in the apps layer) live on
    <app>.mesh.<paas_base_domain>, served by the NetBird reverse proxy (BYOP
    pod) with NetBird-Only Access (access groups ops/ci; windmill/supabase
    use the built-in All group — any connected mesh peer). No admin ingress
    exists. It must be true: no environment may run with public admin UIs
    (oauth2-proxy, the source-IP allowlist and the internal ingress were all
    removed). Local env: true.
  EOT
  validation {
    condition     = var.enable_mesh
    error_message = "Admin UIs would be public: enable_mesh (NetBird reverse proxy) must be true."
  }
}

variable "monitoring_discord_webhook_url" {
  description = <<-EOT
    Manual Discord webhook URL for the observability stack's Alertmanager.
    Fallback only: when discord_bot_token + discord_server_id are set, the
    discord module provisions the channel and webhook and its URL wins.
    Null keeps the blackhole receiver. The URL itself is the credential:
    SOPS-only, never print it.
  EOT
  type      = string
  sensitive = true
  default   = null
}

variable "discord_bot_token" {
  description = <<-EOT
    Discord bot token (Developer Portal -> Bot, no "Bot" prefix). With
    discord_server_id it provisions the alerts channel + webhook in the
    operator's server. The bot must be invited to that server with Manage
    Channels + Manage Webhooks. SOPS key of the same name flows in by
    variable-name match. Empty = Discord provisioning off.
  EOT
  type      = string
  sensitive = true
  default   = ""
}

variable "discord_server_id" {
  description = <<-EOT
    Discord server (guild) snowflake ID the alerts channel is created in.
    The server must already exist — bot tokens cannot create servers.
    Set in the paas unit env.hcl (not a secret). Empty = provisioning off.
  EOT
  type    = string
  default = ""
}

variable "enable_openbao" {
  type        = bool
  default     = true
  description = <<-EOT
    Credential view: OpenBao on openbao.mesh.<paas_base_domain>, NetBird
    ops/ci only, GitHub login through Dex, read-only for the ops team. The
    paas layer runs the server, the apps layer writes the entries. On by
    default; needs enable_mesh and enable_dex (both must stay true anyway).
    Turning it off after the apps layer applied needs a state rm of
    module.openbao_config[0] first — see docs/5-mesh-access.md.
  EOT
}

# Network layer output `password`: the node's admin (SSH) login, shown in the
# credential view's node-admin entry. Empty when the network output is absent.
variable "password" {
  type      = string
  sensitive = true
  default   = ""
}

variable "netbird_api_token" {
  type        = string
  sensitive   = true
  default     = ""
  description = "NetBird Management API personal access token: mesh DNS zone, ops group, reverse-proxy services and the ephemeral CI setup key. Required whenever enable_mesh is true; the GitHub integration only decides whether the CI key is written to the org's repos."

  validation {
    condition     = var.netbird_api_token != "" || !var.enable_mesh
    error_message = "enable_mesh requires netbird_api_token (mesh zone, reverse-proxy services, CI setup key)."
  }
}

variable "netbird_ops_peers" {
  description = <<-EOT
    Peer ids managed into the ops group (escape hatch for peers whose name
    is not unique). Prefer netbird_ops_peer_names; CI peers join ci via the
    setup key. Find the id in the dashboard Peers page or via the API.
  EOT
  type        = list(string)
  default     = []
}

variable "netbird_ops_peer_names" {
  description = <<-EOT
    Operator machine names (NetBird peer name = OS hostname by default)
    resolved to peer ids at plan time and managed into the ops group. Each
    name must match exactly one peer: 0 = device not enrolled or renamed,
    >1 = stale duplicate peers from a reinstall (clean the dashboard). A
    hostname change breaks the lookup — update the list.
  EOT
  type        = list(string)
  default     = []
}

variable "netbird_management_url" {
  description = "NetBird management REST API base URL (restful provider)"
  type        = string
  default     = "https://api.netbird.io"
}

variable "netbird_ops_group" {
  type        = string
  default     = "ops"
  description = "NetBird group of operator peers: mesh-zone distribution and reverse-proxy access group."
}

variable "netbird_ci_group" {
  type        = string
  default     = "ci"
  description = "Existing NetBird group assigned to peers created by the CI setup key."
}

variable "netbird_ci_rotation_hours" {
  type        = number
  default     = 12
  description = "Rotate the CI setup key on the next apply after this many hours. Must stay below netbird_ci_key_lifetime_hours."

  validation {
    condition     = var.netbird_ci_rotation_hours >= 1 && var.netbird_ci_rotation_hours < var.netbird_ci_key_lifetime_hours
    error_message = "netbird_ci_rotation_hours must be at least 1 and below netbird_ci_key_lifetime_hours."
  }
}

# A CI apply joins the mesh with this key before it can run the paas layer that
# rotates it: once the key has expired, only a local targeted rotation renews
# it. With the old 24-hour lifetime that locked CI out after one quiet day.
variable "netbird_ci_key_lifetime_hours" {
  type        = number
  default     = 24
  description = "Lifetime of the ephemeral CI NetBird setup key (NETBIRD_SETUP_KEY). Give it days: a run must never be blocked on an expired key. Rotated on every apply after netbird_ci_rotation_hours."

  validation {
    condition     = var.netbird_ci_key_lifetime_hours >= 24
    error_message = "netbird_ci_key_lifetime_hours must be at least 24 (the shortest lifetime NetBird accepts for a reusable key)."
  }
}

variable "netbird_ci_extra_secret_owner" {
  type        = string
  default     = ""
  description = "Owner of netbird_ci_extra_secret_repos (a user account, e.g. loic-roux-404). Configures the aliased github provider; empty falls back to github_organization."
}

variable "netbird_ci_extra_secret_repos" {
  type        = list(string)
  default     = []
  description = "Bare repository names under netbird_ci_extra_secret_owner that also receive the CI secrets Terraform publishes — NETBIRD_SETUP_KEY, the S3 keys, KUBE_CA, the Dex client. List the repo hosting terraform-apply.yml here: otherwise its NETBIRD_SETUP_KEY is a hand-set copy that goes stale on every rotation."

  validation {
    condition     = length(var.netbird_ci_extra_secret_repos) == 0 || var.netbird_ci_extra_secret_owner != ""
    error_message = "netbird_ci_extra_secret_owner is required when netbird_ci_extra_secret_repos is set."
  }
}
