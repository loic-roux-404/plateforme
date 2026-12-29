locals {
  env          = get_env("ENV_NAME", "prod")
  dependencies = read_terragrunt_config(find_in_parent_folders("dependencies.hcl"))
  wrapper      = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars  = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))
  input_vars = merge(try(local.dependencies.dependency.network.outputs, {}), local.secret_vars, {
    cert_manager_letsencrypt_env = local.env
    repo_variables_prefix        = ""
    object_storage               = try(local.dependencies.dependency.network.outputs.object_storage, {})
    # NetBird-Only admin access (reverse proxy). The PAT comes from the env YAML.
    enable_mesh = true
    # CD lives in THIS wrapper repo (.github/workflows/terraform-apply.yml):
    # Terraform publishes the CI secrets (NETBIRD_SETUP_KEY, S3 keys, KUBE_CA,
    # Dex client) here. Without this the setup key is a stale hand-set copy.
    netbird_ci_extra_secret_owner = "org-404"
    netbird_ci_extra_secret_repos = ["secrets"]
    # The local paas state already owns group "ops" in the SAME NetBird Cloud
    # account — two states must never own one group (destroy in either would
    # delete it for both). Prod gets its own group.
    netbird_ops_group = "ops-prod"
    # Operator Mac peer (same machine/account as local), code-managed into ops-prod.
    netbird_ops_peers = ["dceid9tkf8rc73c05tt0"]
    # tf-root-paas node_hostname defaults to "nixos" and the network output is
    # named k3s_node_name — feed it explicitly or the kube.mesh A-record peer
    # lookup (data.netbird_peers.node, filter by name) finds nothing.
    node_hostname = try(local.dependencies.dependency.network.outputs.k3s_node_name, "")
    # Discord alerting: the operator creates the server and the bot (invite
    # with Manage Channels + Manage Webhooks). discord_bot_token AND
    # discord_server_id come from the env YAML by name match; try() keeps the
    # YAML value winning over this fallback (a hardcoded "" here would clobber
    # it in the merge). Empty = provisioning off (manual URL or blackhole).
    discord_server_id = try(local.secret_vars.discord_server_id, "")
  })
}