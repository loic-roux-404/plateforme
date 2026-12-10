# Plan-level proof of the admin-UI gate without a cluster or a GitHub org:
# oauth2-proxy is gone, so the mesh allowlist is the only gate.
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "github" {}
mock_provider "aws" {}
mock_provider "time" {}
mock_provider "netbird" {}
mock_provider "http" {}

# The mocked cluster lookup answers null; the gateway IP is derived from it.
override_module {
  target = module.cluster_infos
  outputs = {
    ingress_controller_ip = "192.168.2.30"
  }
}

# The ops client secret is generated at apply time; pin it so the login
# command that embeds it is known during the plan.
override_resource {
  target          = random_password.github_ops_client_secret
  override_during = plan
  values = {
    result = "test-ops-secret"
  }
}

# Known ACME URLs: the local env derives them from the mocked cluster IPs,
# which would make the http data source count unknown at plan time.
variables {
  k3s_endpoint  = "192.0.2.10"
  k3s_node_name = "node"
  k3s_config = {
    cluster_ca_certificate = "ca"
    client_certificate     = "crt"
    client_key             = "key"
  }
  cert_manager_letsencrypt_env = "staging"
  # The token is required when the integration and the mesh are both on.
  enable_github_integration = false
}

run "mesh_off_is_rejected" {
  command = plan

  variables {
    enable_mesh = false
  }

  expect_failures = [var.enable_mesh]
}

run "admin_ingresses_carry_only_the_mesh_allowlist" {
  command = plan

  variables {
    enable_mesh = true
  }

  assert {
    # A map never equals an object literal in HCL: compare the keys instead.
    condition = (
      length(local.admin_ingress_annotations) == 2 &&
      local.admin_ingress_annotations["nginx.ingress.kubernetes.io/allowlist-source-range"] == "100.64.0.0/10" &&
      local.admin_ingress_annotations["nginx.ingress.kubernetes.io/whitelist-source-range"] == "100.64.0.0/10"
    )
    error_message = "the admin Ingresses must carry the mesh allowlist and no other gate."
  }

  assert {
    condition     = !contains([for c in module.dex[0].dex_clients : c.id], local.apps_team_name)
    error_message = "the oauth2-proxy static client (apps team) must be gone from Dex."
  }

  assert {
    condition     = length(module.dex[0].dex_clients) == 2
    error_message = "Dex must keep exactly the ops and GitHub Actions clients."
  }
}

run "login_command_joins_the_mesh" {
  command = plan

  variables {
    enable_mesh = true
  }

  assert {
    condition = (
      strcontains(local.oidc_login_setup_command_ops, "sudo netbird up") &&
      strcontains(local.oidc_login_setup_command_ops, "kubectl config set-credentials oidc")
    )
    error_message = "the login command must join NetBird and still configure the Dex kubeconfig."
  }
}

run "ci_key_needs_only_the_mesh_and_the_token" {
  command = plan

  variables {
    enable_mesh               = true
    enable_github_integration = false
    netbird_api_token         = "test-token"
  }

  assert {
    condition     = length(netbird_setup_key.ci) == 1
    error_message = "the CI key must be created without the GitHub integration."
  }

  assert {
    condition     = length(module.github_org_repos_config) == 0
    error_message = "no repo secret may be written without the GitHub integration."
  }
}

run "no_ci_key_without_the_token" {
  command = plan

  variables {
    enable_mesh               = true
    enable_github_integration = false
    netbird_api_token         = ""
  }

  assert {
    condition     = length(netbird_setup_key.ci) == 0
    error_message = "the CI key must not be created without the NetBird token."
  }
}
