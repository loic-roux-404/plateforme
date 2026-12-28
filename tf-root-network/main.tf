locals {
  private_ip_cidrs = [
    "^127\\.", "^10\\.", "^172\\.(1[6-9]|2[0-9]|3[0-1])\\.", "^192\\.168\\."
  ]
  is_private_ip = length([
    for cidr in local.private_ip_cidrs :
    cidr if can(regex(cidr, var.machine.node_ip))
  ]) > 0
  all_domains = concat([var.paas_base_domain], var.additional_domains)
  # vmnet-shared bridge host (last octet .1) — runs pebble (:14000/:15000) and
  # minio (:9000) on the local env. Regex, not substr: multi-digit last octets
  # (e.g. static .100) must collapse to .1, not .101.
  gateway_ip = replace(var.machine.node_ip, "/\\.[0-9]+$/", ".1")
}

module "gandi_domain" {
  for_each    = local.is_private_ip ? toset([]) : toset(local.all_domains)
  source      = "../tf-modules-cloud/gandi"
  gandi_token = var.gandi_token
  domain      = each.value
  target_ip   = var.machine.node_ip
}

resource "random_password" "admin_password" {
  length           = 16
  special          = true
  override_special = "!#$%&*()-_=+[]{}<>:?"
  keepers = {
    node_id = var.machine.node_id
  }
}

# Node enrolment key, code-managed: the SOPS-authored reusable key expired
# silently ("setup key is invalid" at boot → node NeedsLogin → kubectl over
# the mesh dead). Reusable, no auto groups (the node is not an admin peer),
# no expiry. Rotation: taint this resource. Lives in the network layer
# because the deploy consumes it at node boot — reading it from the paas
# layer would make network depend on paas, which depends on network.
resource "netbird_setup_key" "node" {
  count     = var.enable_mesh ? 1 : 0
  name      = "node-${var.paas_base_domain}"
  type      = "reusable"
  ephemeral = false
}

module "deploy" {
  source       = "../tf-modules-nix/deploy"
  node_id      = var.machine.node_id
  node_address = var.machine.node_ip
  config = {
    node_hostname = var.machine.node_hostname
    node_ip       = var.machine.node_ip
  }
  nix_flake       = var.nix_flake
  nix_flake_reset = var.nix_flake_reset
  ssh_connection  = var.ssh_connection
  nixos_transient_secrets = {
    nodeIp                   = var.machine.node_ip
    dexClientId              = var.github_team
    password                 = random_password.admin_password.bcrypt_hash
    paasDomain               = var.paas_base_domain
    githubActionsDexClientId = var.github_action_client_id
    netbirdSetupKey          = var.enable_mesh ? netbird_setup_key.node[0].key : var.netbird_setup_key
    # sops values are strings; the YAML list would not be one. Comma-separated:
    # the value is the body of an nft set (sops.templates."sshgate.nft", loaded
    # by `nft -f`, which rejects a list that is not comma-separated or is empty)
    sshAllowlist = join(", ", var.ssh_allowlist)
    # MCP credentials + git email: nixos/deploy.nix declares these sops keys
    # unconditionally, so they must ALWAYS be present in the node yaml.
    gh_token          = var.gh_token
    parrallel_api_key = var.parrallel_api_key
    context7_api_key  = var.context7_api_key
    email             = var.email
  }
}

module "k3s_get_config" {
  # deploy can reboot the node (switchInhibitors) — the IP must only be used
  # after that reboot has settled, or the lease has moved on
  depends_on                 = [module.deploy]
  source                     = "../tf-modules-cloud/k3s-get-config"
  ssh_connection             = var.ssh_connection
  node_hostname              = module.deploy.config.node_ip
  api_endpoint               = var.api_endpoint
  remote_k3s_config_location = var.remote_k3s_config_location
}

# Admin UIs are exposed by the NetBird reverse proxy in the paas layer
# (BYOP pod, NetBird-Only Access). The network layer keeps the node deploy,
# wt0 peer, SSH gate and Dex login only.
output "password" {
  value     = random_password.admin_password.result
  sensitive = true
}

output "k3s_node_name" {
  value = var.machine.node_hostname
}

output "k3s_endpoint" {
  value     = module.k3s_get_config.k3s_endpoint
  sensitive = true
}

output "k3s_port" {
  value = "6443"
}

output "k3s_config" {
  sensitive = true
  value     = module.k3s_get_config.k3s_config
}

output "object_storage" {
  value     = var.object_storage
  sensitive = true
}

# Node bearer session for the T3 orchestration API (t3-environments tokens).
# Issued at Nix activation, read back over the deploy SSH; empty without a
# T3 worker. The Mac's token is operator-issued and lives in wrapper SOPS.
output "t3_terraform_token" {
  value     = module.deploy.t3_terraform_token
  sensitive = true
}
