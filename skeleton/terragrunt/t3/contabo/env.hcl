# T3 Code topology (desktop <-> node worker), applied FROM THE DESKTOP:
#   paas t3 apply contabo
# CI never applies this unit — the desktop's own server is one of the two
# environments (see .github/workflows/terraform-apply.yml, layers filter).
#
# Operator values live in the wrapper SOPS file (prod.yaml):
#   t3_desktop_token  bearer session issued ON the desktop, once a year:
#                       t3 auth session issue --scope access:read \
#                         --scope access:write --scope orchestration:read \
#                         --scope settings:write \
#                         --ttl 8760h --label terraform --token-only
#                     (settings:write lets the unit manage the GitHub token;
#                     sessions issued without it must be reissued)
#   t3_desktop_name   the desktop's T3 environment name (`t3 environment name`)
#
# The node needs no operator step: its session is issued by the node's Nix
# activation and read from the network unit's output.
locals {
  env          = get_env("ENV_NAME", "prod")
  dependencies = read_terragrunt_config(find_in_parent_folders("dependencies.hcl"))
  wrapper      = dirname(dirname(find_in_parent_folders("root.hcl")))
  secret_vars  = yamldecode(sops_decrypt_file("${local.wrapper}/${local.env}.yaml"))

  domain       = local.secret_vars.paas_base_domain
  desktop_name = try(local.secret_vars.t3_desktop_name, "desktop")

  input_vars = {
    environments = {
      contabo-master-0 = {
        name = "contabo-master-0"
        url  = "https://t3.mesh.${local.domain}"
      }
      desktop = {
        name     = local.desktop_name
        url      = "https://mac.mesh.${local.domain}" # the node links back through this front (paas: enable_t3_desktop)
        exposure = "public"
        api_url  = "http://127.0.0.1:3773" # this unit runs ON the desktop: talk to its own server on loopback
      }
    }
    tokens = {
      contabo-master-0 = local.dependencies.dependency.network.outputs.t3_terraform_token
      desktop          = try(local.secret_vars.t3_desktop_token, "")
    }
    # Inbound acceptance allowlist: which peer may link INTO each side, and
    # the highest access it gets there.
    inbound_ceilings = {
      contabo-master-0 = { "${local.desktop_name}" = "full-access" }
      desktop          = { "contabo-master-0" = "full-access" }
    }
    machine_links = {
      desktop-node = {
        source          = "desktop"
        target          = "contabo-master-0"
        direction       = "bidirectional"
        outbound_access = "full-access" # desktop agents work on the node
        inbound_access  = "full-access" # node agents work on the desktop
      }
    }
    force_relink = false
    # GitHub source-control token (PRs/issues in T3): the operator PAT already
    # in the wrapper SOPS file (gh_token, same one the MCP servers use). Both
    # servers get it; missing key = no token managed.
    github_tokens = {
      for k, t in {
        contabo-master-0 = try(local.secret_vars.gh_token, "")
        desktop          = try(local.secret_vars.gh_token, "")
      } : k => t if t != ""
    }
  }
}
