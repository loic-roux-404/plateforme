# Dex is count-gated on enable_dex: migrate the existing single-instance state
# instead of destroying and recreating it.
moved {
  from = module.dex
  to   = module.dex[0]
}

module "cluster_infos" {
  source = "../tf-modules-k8s/cluster-infos"
}

locals {
  github = var.enable_github_integration
  # The CI key needs only NetBird. Writing it to the org's repos still needs
  # the GitHub integration (AGENTS pitfall 10: local must not fan out).
  netbird_ci = var.enable_mesh && var.netbird_api_token != ""
  # team names come from the real org when the integration is on; local
  # placeholders keep the dex static clients shaped the same
  ops_team_name  = local.github ? module.github_ops[0].team_name : "local-ops-team"
  apps_team_name = local.github ? module.github_apps[0].team_name : "local-apps-team"
  repositories   = local.github ? module.github_org_repos_config[0].repositories : []

  dex_hostname = "dex.${var.paas_base_domain}"

  # Credential view (OpenBao): mesh-only, ops/ci gate, GitHub login through
  # Dex. Needs the mesh (the only path to the UI) and Dex (the only IdP).
  openbao = var.enable_openbao && var.enable_mesh && var.enable_dex

  # Admin UIs: NetBird reverse proxy (BYOP pod, NetBird-Only access). One
  # entry per admin Service; the proxy dials it directly over cluster DNS
  # (target_type cluster + direct_upstream). No ingress in the admin path.
  # mesh_wide: any connected mesh peer (built-in All group), no ops/ci
  # membership needed. The app's own login or LiteLLM master key remains the
  # account gate.
  cluster_admin_services = var.enable_mesh ? merge(
    {
      longhorn = { service = "longhorn-frontend", namespace = "longhorn-system", port = 80, mesh_wide = false }
      windmill = { service = "windmill-app", namespace = "windmill", port = 8000, mesh_wide = true }
      n8n      = { service = "n8n", namespace = "n8n", port = 5678, mesh_wide = false }
      supabase = { service = "supabase-supabase-kong", namespace = "supabase", port = 8000, mesh_wide = true }
      litellm  = { service = "litellm", namespace = "litellm", port = 4000, mesh_wide = true }
      # Observability UI: Perses serves metrics AND logs (LogsQL dashboard).
      # No login of its own, and it can write/delete data: ops group only.
      # VictoriaLogs' own UI is not exposed; journald ingestion goes straight
      # to the fixed ClusterIP, never through the proxy.
      metrics = { service = module.monitoring.perses_service, namespace = module.monitoring.namespace, port = 8080, mesh_wide = false }
    },
    # the credential view holds every operator credential: ops/ci only
    local.openbao ? {
      openbao = { service = "openbao", namespace = "openbao", port = 8200, mesh_wide = false }
    } : {},
  ) : {}

  # Node-hosted upstreams (no cluster Service): the proxy dials the node's
  # flannel.1 address directly — Calico accepts workload->host traffic and
  # mesh peers have no route to that address, so the upstream never listens
  # on the mesh. node_pod_ip is assigned at runtime by Canal; the node unit
  # resolves the same address at start (nixos/t3code.nix).
  node_admin_services = var.enable_mesh && var.enable_t3_worker ? {
    t3 = { host = var.node_pod_ip, port = 3773, ui_port = 3774 }
  } : {}

  # Operator desktop (Mac) T3 worker: a machine running the NetBird client,
  # reached through the proxy's embedded client (peer target), not from the
  # proxy's host stack. ops-only: it runs code as the operator's own user.
  peer_admin_services = var.enable_mesh && var.enable_t3_desktop ? {
    mac = { peer = var.t3_desktop_peer, port = 3773, ui_port = 3774 }
  } : {}

  # Surfaces narrower than ops/ci: the observability UI accepts writes and
  # deletes from anyone who reaches it, so CI gets no route either.
  ops_only_admin_services = toset(["metrics"])

  # Catalog only: which app gets which gate (access = all | ops_ci | ops).
  # Group-id resolution and target shaping live in the netbird module.
  admin_services = merge(
    {
      for name, s in local.cluster_admin_services : name => {
        host    = "${s.service}.${s.namespace}.svc.cluster.local"
        port    = s.port
        ui_port = null
        access  = contains(local.ops_only_admin_services, name) ? "ops" : (s.mesh_wide ? "all" : "ops_ci")
      }
    },
    {
      for name, s in local.node_admin_services : name => {
        host    = s.host
        port    = s.port
        ui_port = s.ui_port
        access  = var.t3_mesh_wide ? "all" : "ops"
      }
    },
    {
      for name, s in local.peer_admin_services : name => {
        peer    = s.peer
        port    = s.port
        ui_port = s.ui_port
        access  = "ops"
      }
    },
  )

  mesh_domain = "mesh.${var.paas_base_domain}"
  # ACME's HTTP-01 self-check runs inside cert-manager: the proxy cert's mesh
  # SANs need the same CoreDNS rewrite as the public hosts.
  mesh_services = [for item in keys(local.admin_services) : "${item}.mesh"]
  # longhorn has no public host (admin UI only, reverse-proxy path)
  all_services_subdomains = concat(["dex"], var.services_subdomains, local.mesh_services)
  ingress_hosts_internals = [for item in local.all_services_subdomains : "${item}.${var.paas_base_domain}"]

  # Bucket names must be lowercase, 3-63 chars, DNS-compliant.
  # Derived here (composition layer) so the contabo-s3 module stays generic.
  repo_bucket_names = {
    for repo in local.repositories :
    repo => lower(substr("${var.bucket_prefix}-${replace(repo, "/[^a-z0-9-]/", "-")}", 0, 63))
  }

  # bridge gateway (last octet .1) where pebble runs — regex because the
  # substr+1 trick breaks on multi-digit octets (.100 → .101)
  gateway_ip = replace(module.cluster_infos.ingress_controller_ip, "/\\.[0-9]+$/", ".1")

  # Dynamic local environment URLs using gateway IP
  letsencrypt_envs_dynamic = merge(
    var.letsencrypt_envs,
    var.cert_manager_letsencrypt_env == "local" ? {
      local = "https://${local.gateway_ip}:14000/dir"
    } : {}
  )

  letsencrypt_envs_ca_certs_dynamic = merge(
    var.letsencrypt_envs_ca_certs,
    var.cert_manager_letsencrypt_env == "local" ? {
      local = "https://${local.gateway_ip}:15000/roots/0"
    } : {}
  )

  cert_manager_acme_url         = local.letsencrypt_envs_dynamic[var.cert_manager_letsencrypt_env]
  cert_manager_acme_ca_cert_url = local.letsencrypt_envs_ca_certs_dynamic[var.cert_manager_letsencrypt_env]
}

data "http" "paas_internal_acme_ca" {
  count    = local.cert_manager_acme_ca_cert_url != "" ? 1 : 0
  url      = local.cert_manager_acme_ca_cert_url
  insecure = var.cert_manager_letsencrypt_env == "local"
}

module "cert_manager" {
  depends_on               = [module.cluster_infos]
  source                   = "../tf-modules-k8s/cert-manager"
  internal_acme_ca_content = length(data.http.paas_internal_acme_ca) > 0 ? data.http.paas_internal_acme_ca[0].response_body : null
  cert_manager_acme_url    = local.cert_manager_acme_url
  letsencrypt_env          = var.cert_manager_letsencrypt_env
  cert_manager_email       = var.cert_manager_email
}

module "longhorn" {
  source         = "../tf-modules-k8s/longhorn"
  object_storage = var.object_storage
  backup_bucket  = module.contabo_s3_longhorn.bucket_name
  # local dev runs on a 16 GiB VM: the 25% default reserve blocks every new
  # replica once containerd images fill the disk
  storage_minimal_available_percentage = var.cert_manager_letsencrypt_env == "local" ? 5 : 25
}

# Observability: VictoriaMetrics (metrics) + VictoriaLogs (logs), scraped by
# vmagent and collected by vlagent, alerts through vmalert -> Alertmanager.
# Discord alert objects: one text channel + webhook in the operator's server
# (bot token + server ID). Counted off when either is missing; Alertmanager
# then falls back to the manual webhook URL, or blackhole.
module "discord" {
  source = "../tf-modules-monitoring/discord"
  count  = var.discord_bot_token != "" && var.discord_server_id != "" ? 1 : 0

  server_id = var.discord_server_id
}

# Needs Longhorn for the two databases' volumes. Alerts go to Discord when a
# webhook URL exists (provisioned or manual), blackhole otherwise.
module "monitoring" {
  source     = "../tf-modules-monitoring/victoria"
  depends_on = [module.longhorn]

  dex_namespace             = var.dex_namespace
  alert_discord_webhook_url = try(module.discord[0].webhook_url, var.monitoring_discord_webhook_url)
  # Alert Source links follow the only operator route to Perses: the mesh
  # reverse proxy. Without the mesh there is no reachable UI, keep the default.
  alert_source_base_url = var.enable_mesh ? "https://metrics.mesh.${var.paas_base_domain}" : null
}

module "contabo_s3_longhorn" {
  source      = "../tf-modules-cloud/contabo-s3"
  bucket_name = lower(substr("${var.bucket_prefix}-longhorn", 0, 63))
}

module "internal_ca" {
  source                  = "../tf-modules-k8s/internal-ca"
  for_each                = var.cert_manager_letsencrypt_env == "local" ? toset(["internal-ca"]) : toset([])
  ingress_hosts_internals = local.ingress_hosts_internals
  ingress_controller_ip   = module.cluster_infos.ingress_controller_ip
}

module "github_ops" {
  count               = local.github ? 1 : 0
  source              = "../tf-modules-github/team"
  github_token        = var.github_token
  github_organization = var.github_organization
  github_team         = var.github_team
  roles               = ["admin"]
  description         = "The Ops team"
}

module "github_apps" {
  count               = local.github ? 1 : 0
  source              = "../tf-modules-github/team"
  github_token        = var.github_token
  github_organization = var.github_organization
  github_team         = var.github_apps_team
  description         = "The applications team"
}

resource "random_password" "github_apps_client_secret" {
  length  = 32
  special = false
}

resource "random_password" "github_ops_client_secret" {
  length  = 32
  special = false
}

resource "random_password" "github_action_client_secret" {
  length  = 32
  special = false
}

module "dex" {
  count                = var.enable_dex ? 1 : 0
  depends_on           = [module.cert_manager.reflector_metadata_name]
  source               = "../tf-modules-k8s/dex"
  dex_namespace        = var.dex_namespace
  dex_hostname         = local.dex_hostname
  github_client_id     = var.github_client_id
  github_client_secret = var.github_client_secret
  # local: no real org behind the wrapper — static clients only
  enable_github_connector = local.github
  dex_github_orgs = local.github ? [{
    name  = var.github_organization
    teams = [local.ops_team_name, local.apps_team_name]
  }] : []
  k8s_ingress_class           = var.k8s_ingress_class
  cert_manager_cluster_issuer = module.cert_manager.issuer
  dex_extra_volume_mounts     = module.cert_manager.root_ca_config_map_volume_mounts
  dex_extra_volumes           = module.cert_manager.root_ca_config_map_volume
  static_clients = concat([{
    id   = local.ops_team_name
    name = local.ops_team_name
    redirectURIs = [
      "http://127.0.0.1/oidc/callback",
      "http://localhost:8000"
    ]
    secret = try(local.dex_secrets[local.ops_team_name], local.dex_client_seeds[local.ops_team_name])
    public = false
    }, {
    id           = var.github_action_client_id
    name         = var.github_action_client_id
    public       = true
    redirectURIs = []
    secret       = try(local.dex_secrets[var.github_action_client_id], local.dex_client_seeds[var.github_action_client_id])
    }, {
    # Windmill SSO: the mesh UI logs in through this Dex client (GitHub
    # connector, org members of the ops/apps teams). Callback path is
    # windmill's `{BASE_URL}/user/login_callback/{oauths key}`. Secret reuses
    # the apps-team password left over from the removed oauth2-proxy client.
    id   = "windmill"
    name = "windmill"
    redirectURIs = [
      "https://windmill.mesh.${var.paas_base_domain}/user/login_callback/dex"
    ]
    secret = try(local.dex_secrets["windmill"], local.dex_client_seeds["windmill"])
    public = false
    }, {
    # Supabase app-user SSO: GoTrue custom OIDC provider (supabase-config
    # module). Callback is API_EXTERNAL_URL + "/callback", so the redirect
    # lands on Kong's open /auth/v1/callback route. Secret reuses the
    # apps-team password, same as windmill.
    id   = "supabase"
    name = "supabase"
    redirectURIs = [
      "https://supabase.${var.paas_base_domain}/auth/v1/callback"
    ]
    secret = try(local.dex_secrets["supabase"], local.dex_client_seeds["supabase"])
    public = false
    }], local.openbao ? [{
    # OpenBao credential view: the ops team signs in through Dex (OIDC).
    # Callback is the UI's OIDC path on the mesh host; localhost:8250 serves
    # `bao login -method=oidc`. Secret reuses the apps-team password, same as
    # windmill and supabase.
    id   = "openbao"
    name = "openbao"
    redirectURIs = [
      "https://openbao.mesh.${var.paas_base_domain}/ui/vault/auth/oidc/oidc/callback",
      "http://localhost:8250/oidc/callback"
    ]
    secret = try(local.dex_secrets["openbao"], local.dex_client_seeds["openbao"])
    public = false
  }] : [])
}

# Credential view server. The apps layer (openbao-config) fills it: KV mount,
# read-only policy, OIDC login, one entry per service. The catalog entry above
# fronts it ops/ci-only; the proxy certificate gains its SAN from the catalog.
module "openbao" {
  count     = local.openbao ? 1 : 0
  source    = "../tf-modules-k8s/openbao"
  mesh_host = "openbao.${local.mesh_domain}"
}

# Credentials this layer owns. Seeded once from the legacy random_password
# values (no rotation), then OpenBao is authoritative: the store is read back,
# so a value rotated in the UI reaches Dex on the next apply. New credentials
# go in `generate` and get their entropy from OpenBao itself.
module "openbao_credentials" {
  count  = local.openbao ? 1 : 0
  source = "../tf-modules-k8s/openbao-credentials"

  # the mesh service and its certificate must exist before the API is reachable
  depends_on = [module.openbao, module.netbird]

  seed = {
    dex-clients    = local.dex_client_seeds
    github-actions = local.ci_repo_secrets
    node-admin     = { host = var.k3s_endpoint, username = "admin", password = var.password }
  }
}

locals {
  # Legacy generators: kept only to seed the store on first apply. Once the
  # entry exists they are inert — remove them with a state rm, not a destroy.
  dex_client_seeds = {
    (local.ops_team_name)         = random_password.github_ops_client_secret.result
    (var.github_action_client_id) = random_password.github_action_client_secret.result
    windmill                      = random_password.github_apps_client_secret.result
    supabase                      = random_password.github_apps_client_secret.result
    openbao                       = random_password.github_apps_client_secret.result
  }

  dex_secrets = local.openbao ? module.openbao_credentials[0].values["dex-clients"] : local.dex_client_seeds
}

resource "kubernetes_cluster_role_binding_v1" "dex_github_cluster_admin" {
  for_each = local.github && var.enable_dex ? toset(["${var.github_organization}:${local.ops_team_name}"]) : toset([])

  metadata {
    name = "kubeapps-${replace(each.value, ":", "-")}-cluster-admin"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "cluster-admin"
  }

  subject {
    kind      = "Group"
    name      = each.value
    api_group = "rbac.authorization.k8s.io"
  }
}

module "contabo_s3" {
  for_each    = local.repo_bucket_names
  source      = "../tf-modules-cloud/contabo-s3"
  bucket_name = each.value
}

# NetBird account config + BYOP proxy pod, one module. The token guard
# (local.netbird_ci) keeps the resources out of the plan when the
# enable_mesh validation is about to reject a missing token. The issuer
# expression orders the proxy certificate behind cert-manager.
module "netbird" {
  source = "../tf-modules-k8s/netbird"
  # the token-is-set bool gates the module's for_each; the bool itself is
  # not secret (enable_mesh is a public output), only the token is.
  enabled               = nonsensitive(local.netbird_ci)
  base_domain           = var.paas_base_domain
  admin_services        = local.admin_services
  ops_group             = var.netbird_ops_group
  ci_group              = var.netbird_ci_group
  ops_peers             = var.netbird_ops_peers
  ops_peer_names        = var.netbird_ops_peer_names
  ci_rotation_hours     = var.netbird_ci_rotation_hours
  ci_key_lifetime_hours = var.netbird_ci_key_lifetime_hours
  node_hostname         = var.node_hostname
  issuer_name           = module.cert_manager.issuer
}

# Extraction of the NetBird resources into tf-modules-k8s/netbird: keep the
# live state (recreating restful_operation.proxy_token would mint a new BYOP
# token and break the running proxy). Data sources re-read, no move needed.
moved {
  from = time_rotating.netbird_ci_key
  to   = module.netbird.time_rotating.netbird_ci_key
}

moved {
  from = netbird_setup_key.ci
  to   = module.netbird.netbird_setup_key.ci
}

moved {
  from = netbird_group.ops
  to   = module.netbird.netbird_group.ops
}

moved {
  from = restful_operation.proxy_token
  to   = module.netbird.restful_operation.proxy_token
}

moved {
  from = netbird_dns_zone.mesh
  to   = module.netbird.netbird_dns_zone.mesh
}

moved {
  from = netbird_dns_record.kube
  to   = module.netbird.netbird_dns_record.kube
}

moved {
  from = netbird_dns_record.node
  to   = module.netbird.netbird_dns_record.node
}

moved {
  from = restful_resource.admin_service
  to   = module.netbird.restful_resource.admin_service
}

moved {
  from = module.netbird_proxy
  to   = module.netbird.module.netbird_proxy
}

# CI credentials published to the org repos, and the github-actions entry of
# the credential view: one source of truth for both.
locals {
  ci_repo_secrets = merge(
    {
      KUBE_CA           = base64encode(var.k3s_config.cluster_ca_certificate)
      S3_ACCESS_KEY     = var.object_storage.access_key
      S3_SECRET_KEY     = var.object_storage.secret_key
      DEX_CLIENT_SECRET = random_password.github_action_client_secret.result
      DEX_CLIENT_ID     = var.github_action_client_id
    },
    local.github && local.netbird_ci ? {
      NETBIRD_SETUP_KEY = module.netbird.ci_setup_key
    } : {},
  )
}

module "github_org_repos_config" {
  count  = local.github ? 1 : 0
  source = "../tf-modules-github/repos-config"
  providers = {
    github          = github
    github.ci_extra = github.ci_extra
  }
  github_token        = var.github_token
  github_organization = var.github_organization
  extra_repositories  = var.netbird_ci_extra_secret_repos
  repo_secrets        = local.ci_repo_secrets

  repo_variables = {
    "${var.repo_variables_prefix}k8s_api_url" = "https://${var.k3s_endpoint}:${var.k3s_port}"
    "${var.repo_variables_prefix}s3_endpoint" = var.object_storage.s3_url != "" ? var.object_storage.s3_url : "https://${var.object_storage.region}.contabostorage.com"
    "${var.repo_variables_prefix}dex_url"     = "https://${local.dex_hostname}"
  }

  per_repo_variables = {
    for repo, bucket in local.repo_bucket_names :
    repo => { "${var.repo_variables_prefix}s3_bucket" = bucket }
  }
}

data "kubernetes_all_namespaces" "cluster_namespaces" {}

# Reusable CI RBAC: aggregated "extended edit" ClusterRole (everything in the
# upstream `edit` role + CRD/APIService/cluster-RBAC CRUD + ARC CRD group),
# bound per CI namespace to the GitHub Actions Dex user.
module "ci_rbac" {
  source    = "../tf-modules-k8s/ci-rbac"
  role_name = "ci-edit"

  namespaces = setunion(
    toset(var.ci_authorized_namespaces),
    toset(local.repositories),
    toset([var.arc_namespace]),
  )

  subjects = [{ kind = "User", name = var.github_organization }]
}

output "netbird_ci_setup_key" {
  sensitive   = true
  description = "Ephemeral NetBird setup key for CI runners. Already published as the NETBIRD_SETUP_KEY repo secret when the GitHub integration is on; publish it by hand otherwise."
  value       = module.netbird.ci_setup_key
}

output "cert_manager_cluster_issuer" {
  value = module.cert_manager.issuer
}

output "dex_clients" {
  sensitive = true
  value     = var.enable_dex ? module.dex[0].dex_clients : []
}

output "dex_hostname" {
  value = var.enable_dex ? module.dex[0].dex_hostname : null
}

output "github_apps_team" {
  value = local.apps_team_name
}

output "github_ops_team" {
  value = local.ops_team_name
}

output "enable_mesh" {
  value = var.enable_mesh
}

# What the apps layer needs to fill the credential view: how to reach the
# server, plus the entries only this layer knows (CI credentials, Dex client
# secrets, node admin). null when the view is off — the apps module then has
# no resources.
output "openbao" {
  sensitive = true
  value = local.openbao ? {
    address  = module.openbao[0].connection.address
    username = module.openbao[0].connection.username
    password = module.openbao[0].connection.password
    # internal ACME root, local only: OpenBao validates Dex's discovery URL
    # when the apps layer writes the OIDC method. null on prod (Let's Encrypt).
    discovery_ca_pem = length(data.http.paas_internal_acme_ca) > 0 ? data.http.paas_internal_acme_ca[0].response_body : null
    entries = {
      github-actions = local.ci_repo_secrets
      dex-clients    = { for c in module.dex[0].dex_clients : c.id => c.secret }
      node-admin     = { host = var.k3s_endpoint, username = "admin", password = var.password }
    }
  } : null
}

locals {
  dex_client_ops = [
    for client in module.dex[0].dex_clients :
    client
    if client.id == local.ops_team_name
  ][0]

  # The admin UIs are reached over the NetBird mesh. The first login on a
  # machine starts the client and opens the SSO login in a browser.
  oidc_login_setup_command_ops = <<EOF
%{if var.enable_mesh}
if [ ! -S /var/run/netbird/sock ] || ! netbird status 2>/dev/null | grep -q 'Management: Connected'; then sudo netbird up; fi
%{endif~}
kubectl config set-credentials oidc \
  --exec-api-version=client.authentication.k8s.io/v1 \
  --exec-interactive-mode=Never \
  --exec-command=kubectl \
  --exec-arg=oidc-login \
  --exec-arg=get-token \
  --exec-arg="--oidc-issuer-url=https://dex.${var.paas_base_domain}" \
  --exec-arg="--oidc-client-id=${local.dex_client_ops.id}" \
  --exec-arg="--oidc-client-secret=${local.dex_client_ops.secret}" \
  --exec-arg="--oidc-extra-scope=groups" \
  --exec-arg="--oidc-extra-scope=email";

kubectl config set-cluster plateforme --server=https://${var.k3s_endpoint}:${var.k3s_port};
kubectl config set clusters.plateforme.certificate-authority-data '${base64encode(var.k3s_config.cluster_ca_certificate)}';

kubectl config set-context plateforme --user=oidc --cluster=plateforme;

kubectl config use-context plateforme;
EOF
}

output "oidc_login_setup_command_ops" {
  sensitive = true
  value     = local.oidc_login_setup_command_ops
}
