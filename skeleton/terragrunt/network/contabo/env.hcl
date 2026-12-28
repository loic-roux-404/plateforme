locals {
  env          = get_env("ENV_NAME", "prod")
  dependencies = read_terragrunt_config(find_in_parent_folders("dependencies.hcl"))
  wrapper      = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars  = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))
  input_vars = {
    github_team             = local.secret_vars.github_team
    github_action_client_id = local.secret_vars.github_action_client_id
    machine                 = local.dependencies.dependency.cloud.outputs
    paas_base_domain        = local.secret_vars.paas_base_domain
    gandi_token             = local.secret_vars.gandi_token
    # PLATEFORME_REF default = floating main (raw runs); `paas` exports the locked ref.
    # NIX_FLAKE_ATTR=deploy-bootstrap-contabo: prod destroy/reapply window —
    # apiserver structured authn off while dex does not exist (pitfall 11).
    nix_flake       = "${get_env("PLATEFORME_REF", "github:loic-roux-404/plateforme/main")}#${get_env("NIX_FLAKE_ATTR", "deploy-contabo")}"
    nix_flake_reset = "${get_env("PLATEFORME_REF", "github:loic-roux-404/plateforme/main")}#initial-contabo"
    # Mesh enrolment: the node setup key is code-managed in tf-root-network
    # (reusable, non-expiring); needs the NetBird Management PAT.
    enable_mesh        = true
    netbird_api_token  = try(local.secret_vars.netbird_api_token, "")
    additional_domains = local.secret_vars.additional_domains
    object_storage     = try(local.dependencies.dependency.cloud.outputs.object_storage, {})
    # Plan C: the node enrols with this NetBird setup key (empty = the mesh login
    # cannot happen yet) and public SSH is narrowed to these IPv4 addresses once
    # paas.user.sshGate is switched on. Both values live in the wrapper's sops file.
    netbird_setup_key = try(local.secret_vars.netbird_setup_key, "")
    ssh_allowlist     = try(local.secret_vars.ssh_allowlist, [])
    # Node MCP credentials + git email (nixos/deploy.nix renders *.env from
    # these). try() keeps units working before the keys exist in the yaml.
    gh_token          = try(local.secret_vars.gh_token, "")
    parrallel_api_key = try(local.secret_vars.parrallel_api_key, "")
    context7_api_key  = try(local.secret_vars.context7_api_key, "")
    email             = try(local.secret_vars.email, "")
    # Plan C phase 3 step 3: the hostname clients dial for the apiserver.
    # Empty = the node address (public). Set it once the mesh DNS record exists:
    # api_endpoint = "kube.mesh.${local.secret_vars.paas_base_domain}"
  }
}