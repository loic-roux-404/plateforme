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

  # Admin UIs: NetBird reverse proxy (BYOP pod, NetBird-Only access). One
  # entry per admin Service; the proxy dials it directly over cluster DNS
  # (target_type cluster + direct_upstream). No ingress in the admin path.
  # mesh_wide: any connected mesh peer (built-in All group), no ops/ci
  # membership needed. The app's own login or LiteLLM master key remains the
  # account gate.
  cluster_admin_services = var.enable_mesh ? {
    longhorn = { service = "longhorn-frontend", namespace = "longhorn-system", port = 80, mesh_wide = false }
    windmill = { service = "windmill-app", namespace = "windmill", port = 8000, mesh_wide = true }
    n8n      = { service = "n8n", namespace = "n8n", port = 5678, mesh_wide = false }
    supabase = { service = "supabase-supabase-kong", namespace = "supabase", port = 8000, mesh_wide = true }
    litellm  = { service = "litellm", namespace = "litellm", port = 4000, mesh_wide = true }
  } : {}

  # Node-hosted upstreams (no cluster Service): the proxy dials the node's
  # flannel.1 address directly — Calico accepts workload->host traffic and
  # mesh peers have no route to that address, so the upstream never listens
  # on the mesh. node_pod_ip is assigned at runtime by Canal; the node unit
  # resolves the same address at start (nixos/t3code.nix).
  node_admin_services = var.enable_mesh && var.enable_t3_worker ? {
    t3 = { host = var.node_pod_ip, port = 3773 }
  } : {}

  # One NetBird-Only service per upstream: where the proxy dials and which
  # groups may reach it. Node-hosted upstreams run code as the node's admin
  # user — ops only, never ci or All.
  admin_services = merge(
    {
      for name, s in local.cluster_admin_services : name => {
        host   = "${s.service}.${s.namespace}.svc.cluster.local"
        port   = s.port
        groups = tolist(s.mesh_wide ? [data.netbird_group.all[0].id] : [netbird_group.ops[0].id, data.netbird_group.ci[0].id])
      }
    },
    {
      for name, s in local.node_admin_services : name => {
        host   = s.host
        port   = s.port
        groups = tolist([netbird_group.ops[0].id])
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

  # Admin UI gate: NetBird-Only reverse-proxy services (access groups ops/ci,
  # or the built-in All group for mesh_wide services).
  # The token guard keeps the NetBird resources out of the plan when the
  # enable_mesh validation is about to reject a missing token.
  mesh_on = local.netbird_ci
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
  static_clients = [{
    id   = local.ops_team_name
    name = local.ops_team_name
    redirectURIs = [
      "http://127.0.0.1/oidc/callback",
      "http://localhost:8000"
    ]
    secret = random_password.github_ops_client_secret.result
    public = false
    }, {
    id           = var.github_action_client_id
    name         = var.github_action_client_id
    public       = true
    redirectURIs = []
    secret       = random_password.github_action_client_secret.result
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
    secret = random_password.github_apps_client_secret.result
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
    secret = random_password.github_apps_client_secret.result
    public = false
  }]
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

data "netbird_group" "ci" {
  count = local.netbird_ci ? 1 : 0
  name  = var.netbird_ci_group
}

# Built-in group: every peer in the account, cannot be modified or removed.
# Access group for mesh_wide services (windmill, supabase): mesh connection
# is the only gate, no ops/ci membership.
data "netbird_group" "all" {
  count = local.mesh_on ? 1 : 0
  name  = "All"
}

resource "time_rotating" "netbird_ci_key" {
  count = local.netbird_ci ? 1 : 0

  rotation_hours = var.netbird_ci_rotation_hours
}

resource "netbird_setup_key" "ci" {
  count = local.netbird_ci ? 1 : 0

  # The timestamp changes on rotation, forcing a new key and a fresh GitHub secret.
  name        = "github-actions-${time_rotating.netbird_ci_key[0].unix}"
  type        = "reusable"
  ephemeral   = true
  revoked     = false
  auto_groups = [data.netbird_group.ci[0].id]
  # 24 hours is the shortest lifetime NetBird accepts; rotation runs twice in that window.
  expiry_seconds = 86400
  usage_limit    = 100
}

# NetBird-Only reverse-proxy path. The zone distributes mesh DNS to ops/ci
# peers; the proxy supplies the private records for its built-in domains
# ({sub}.{NB_PROXY_DOMAIN}). kube.mesh keeps its A record (kubectl path).
# If a hand-made zone or ops group exists (prod), import it instead of
# creating. Peer membership stays manual (dashboard): the operator machine
# must be in ops, CI peers join ci via the setup key.
resource "netbird_group" "ops" {
  count = local.mesh_on ? 1 : 0
  name  = var.netbird_ops_group
  # Code-managed peer membership (NetBird Cloud has no GitHub IdP group
  # sync): the operator machine's peer id goes here. CI peers join ci via
  # the setup key instead.
  peers = var.netbird_ops_peers
}

# BYOP proxy token, created with the PAT. restful_operation (not
# restful_resource): plain_token exists only in the POST response, and
# restful_resource always reads back after create/update — the list model
# has no plain_token, so the value would be lost. The operation never
# reads back, so the token stays in state. Rotation: taint this resource.
# First apply on a fresh state: -target=restful_operation.proxy_token
# first (sensitive_output is a dynamic type; attribute access fails while
# unknown), then the full apply.
resource "restful_operation" "proxy_token" {
  count = local.mesh_on ? 1 : 0

  path   = "/api/reverse-proxies/proxy-tokens"
  method = "POST"
  body = {
    name       = "byop-${var.paas_base_domain}"
    expires_in = 0
  }
  id_builder           = "$(body.id)"
  delete_method        = "DELETE"
  delete_path          = "/api/reverse-proxies/proxy-tokens/$(body.id)"
  use_sensitive_output = true
}

resource "netbird_dns_zone" "mesh" {
  count   = local.mesh_on ? 1 : 0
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
  count = local.mesh_on ? 1 : 0
  name  = var.node_hostname
}

# the plural data source returns ids only (ip stays null); the singular
# one resolves the peer's mesh IP. Before node enrolment (and on a destroy
# with no peer) ids is null — gate the chain instead of indexing null.
# Phase order: enrol the node (network layer + wt0 login) BEFORE paas apply.
locals {
  node_peer_id = local.mesh_on ? try(data.netbird_peers.node[0].ids[0], null) : null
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
  count                 = local.mesh_on ? 1 : 0
  depends_on            = [module.cert_manager]
  source                = "../tf-modules-k8s/netbird-proxy"
  proxy_token           = restful_operation.proxy_token[0].sensitive_output.plain_token
  domain                = local.mesh_domain
  certificate_dns_names = [for item in keys(local.admin_services) : "${item}.${local.mesh_domain}"]
  issuer_name           = module.cert_manager.issuer
}

# The account cluster only exists once the BYOP proxy has connected; the
# depends_on defers this read to apply time on a fresh state.
data "netbird_reverse_proxy_clusters" "mesh" {
  count      = local.mesh_on ? 1 : 0
  depends_on = [module.netbird_proxy]
}

# One NetBird-Only service per admin UI or node-hosted upstream. private=true
# + access_groups is the gate (the API auto-generates the ACL policy to the
# proxy peer); the target is the account cluster itself with direct_upstream,
# so the in-cluster proxy dials the ClusterIP Service over cluster DNS, or
# the node's flannel.1 address. The netbird provider cannot express
# private/access_groups (0.0.11 and main) — hence restful.
# access_groups is required when private=true: mesh_wide services use the
# built-in All group (any connected peer) instead of ops/ci; node-hosted
# upstreams are ops-only.
resource "restful_resource" "admin_service" {
  for_each = local.admin_services

  path      = "/api/reverse-proxies/services"
  read_path = "/api/reverse-proxies/services/$(body.id)"

  body = {
    name              = each.key
    domain            = "${each.key}.${local.mesh_domain}"
    mode              = "http"
    enabled           = true
    private           = true
    access_groups     = each.value.groups
    pass_host_header  = true
    rewrite_redirects = true
    targets = [{
      target_type = "cluster"
      target_id   = local.mesh_domain
      protocol    = "http"
      host        = each.value.host
      port        = each.value.port
      enabled     = true
      path        = "/"
      options = {
        direct_upstream = true
        path_rewrite    = "preserve"
      }
    }]
  }

  lifecycle {
    precondition {
      condition     = contains([for c in data.netbird_reverse_proxy_clusters.mesh[0].clusters : c.address], local.mesh_domain)
      error_message = "The BYOP account cluster ${local.mesh_domain} is not registered: check the netbird-proxy pod (token, NB_PROXY_DOMAIN, management connection)."
    }
  }
}

module "github_org_repos_config" {
  count               = local.github ? 1 : 0
  source              = "../tf-modules-github/repos-config"
  github_token        = var.github_token
  github_organization = var.github_organization
  repo_secrets = merge(
    {
      KUBE_CA           = base64encode(var.k3s_config.cluster_ca_certificate)
      S3_ACCESS_KEY     = var.object_storage.access_key
      S3_SECRET_KEY     = var.object_storage.secret_key
      DEX_CLIENT_SECRET = random_password.github_action_client_secret.result
      DEX_CLIENT_ID     = var.github_action_client_id
    },
    local.github && local.netbird_ci ? {
      NETBIRD_SETUP_KEY = netbird_setup_key.ci[0].key
    } : {},
  )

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
  value       = local.netbird_ci ? netbird_setup_key.ci[0].key : null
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
