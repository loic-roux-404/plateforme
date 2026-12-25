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
  })
}