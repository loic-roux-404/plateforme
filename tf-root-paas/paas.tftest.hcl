# Plan-level proof of the admin-UI gate without a cluster or a GitHub org:
# NetBird-Only reverse-proxy services are the only admin path (the internal
# ingress, the operator path, the source-IP allowlist and oauth2-proxy were
# all removed).
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "github" {}
mock_provider "aws" {}
mock_provider "time" {}
mock_provider "netbird" {}
mock_provider "http" {}
mock_provider "restful" {}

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

# The account cluster only exists after the BYOP proxy connects; pin the
# lookup so the service precondition is evaluable at plan time.
override_data {
  target          = data.netbird_reverse_proxy_clusters.mesh[0]
  override_during = plan
  values = {
    clusters = [{
      address           = "mesh.kube.test"
      connected_proxies = 1
    }]
  }
}

# The node peer lookup feeds the kube.mesh A record; pin both steps (the
# plural source returns ids only, the singular one the mesh IP).
override_data {
  target          = data.netbird_peers.node[0]
  override_during = plan
  values = {
    ids = ["test-node-peer"]
  }
}

override_data {
  target          = data.netbird_peer.node[0]
  override_during = plan
  values = {
    ip = "100.94.0.10"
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
  enable_github_integration    = false
}

run "mesh_off_is_rejected" {
  command = plan

  variables {
    enable_mesh = false
  }

  expect_failures = [var.enable_mesh]
}

run "mesh_without_the_api_token_is_rejected" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = ""
  }

  expect_failures = [var.netbird_api_token]
}

run "reverse_proxy_is_the_only_gate" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    netbird_ops_peers = ["test-mac-peer"]
  }

  assert {
    condition     = length(restful_operation.proxy_token) == 1
    error_message = "the BYOP proxy token must be created by Terraform (no manual dashboard step)."
  }

  assert {
    condition     = length(netbird_group.ops[0].peers) == 1 && contains(netbird_group.ops[0].peers, "test-mac-peer")
    error_message = "the operator peer must be managed into the ops group."
  }

  assert {
    condition     = length(restful_resource.admin_service) == 5
    error_message = "one NetBird-Only service per admin surface (longhorn, windmill, n8n, supabase, litellm)."
  }

  assert {
    condition     = length(netbird_dns_record.kube) == 1 && netbird_dns_record.kube[0].name == "kube.mesh.kube.test" && netbird_dns_record.kube[0].content == "100.94.0.10"
    error_message = "the kube.mesh A record (kubectl path) must be code-managed and point at the node peer IP."
  }

  assert {
    condition     = length(netbird_dns_record.node) == 1 && netbird_dns_record.node[0].name == "node.mesh.kube.test" && netbird_dns_record.node[0].content == "100.94.0.10"
    error_message = "node.mesh must be a code-managed A record to the node peer IP (the node's generic mesh name)."
  }

  assert {
    condition     = !contains(local.mesh_services, "t3.mesh")
    error_message = "no worker, no t3 front: the t3 service needs enable_t3_worker."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      s.body.private == true && (contains(["windmill", "supabase", "litellm"], k) ? length(s.body.access_groups) == 1 : length(s.body.access_groups) == 2)
    ])
    error_message = "every admin service must be private; windmill/supabase/litellm gate on one group (All), the rest on ops+ci."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      contains(["windmill", "supabase", "litellm"], k) ? s.body.access_groups[0] == data.netbird_group.all[0].id : true
    ])
    error_message = "windmill, supabase and litellm must use the built-in All group: any connected mesh peer, no ops/ci membership."
  }

  assert {
    condition = alltrue([
      for s in restful_resource.admin_service :
      s.body.targets[0].target_type == "cluster" && s.body.targets[0].options.direct_upstream == true
    ])
    error_message = "admin targets must be the proxy cluster with direct_upstream (no mesh routing, no ingress)."
  }

  assert {
    condition     = length(netbird_dns_zone.mesh) == 1 && length(netbird_group.ops) == 1
    error_message = "the mesh zone and the ops group must be managed here (the operator module is gone)."
  }

  assert {
    condition     = length(module.netbird_proxy) == 1
    error_message = "the BYOP proxy pod must be deployed with the mesh on."
  }

  assert {
    condition     = !contains([for c in module.dex[0].dex_clients : c.id], local.apps_team_name)
    error_message = "the oauth2-proxy static client (apps team) must be gone from Dex."
  }

  assert {
    condition     = length(module.dex[0].dex_clients) == 4
    error_message = "Dex must keep the ops, GitHub Actions, windmill and supabase clients."
  }

  assert {
    condition = contains([
      for c in module.dex[0].dex_clients : c.redirectURIs[0] if c.id == "windmill"
    ], "https://windmill.mesh.kube.test/user/login_callback/dex")
    error_message = "the windmill Dex client must redirect to windmill's mesh SSO callback (oauths key 'dex')."
  }

  assert {
    condition = contains([
      for c in module.dex[0].dex_clients : c.redirectURIs[0] if c.id == "supabase"
    ], "https://supabase.kube.test/auth/v1/callback")
    error_message = "the supabase Dex client must redirect to GoTrue's open /auth/v1/callback Kong route."
  }
}

# Node-hosted upstream: the T3 Code worker runs code as the node's admin
# user, so its mesh front is ops-only and dials the node address directly.
run "t3_worker_is_ops_only_behind_the_proxy" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_t3_worker  = true
  }

  assert {
    condition     = length(restful_resource.admin_service) == 6
    error_message = "the t3 worker adds one NetBird-Only service to the five admin UIs."
  }

  # The ops group id is unknown at plan time under the mock provider, so
  # prove the gate by count: one group = ops (the ops+ci pair has two).
  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k != "t3" || (length(s.body.access_groups) == 1 && s.body.targets[0].host == "10.42.1.0" && s.body.targets[0].port == 3773)
    ])
    error_message = "t3 must gate on one group only (ops) and target the node's flannel.1 address."
  }

  assert {
    condition     = contains(local.mesh_services, "t3.mesh") && contains(local.ingress_hosts_internals, "t3.mesh.kube.test")
    error_message = "the t3 mesh host needs the proxy cert SAN and the CoreDNS rewrite like every admin host."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k == "t3" || (contains(["windmill", "supabase", "litellm"], k) ? length(s.body.access_groups) == 1 : length(s.body.access_groups) == 2)
    ])
    error_message = "the five admin UIs keep their gates when the t3 worker is on."
  }
}

run "login_command_joins_the_mesh" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
  }

  assert {
    condition = (
      strcontains(local.oidc_login_setup_command_ops, "sudo netbird up") &&
      strcontains(local.oidc_login_setup_command_ops, "kubectl config set-credentials oidc")
    )
    error_message = "the login command must join NetBird and still configure the Dex kubeconfig."
  }
}

# Regression: with the GitHub integration AND the mesh on, repo_secrets
# carries sensitive values (Dex client secret, NetBird CI key). The pair
# maps feeding for_each must stay non-sensitive (nonsensitive(keys(...)))
# or the plan dies with "Invalid for_each argument ... has a sensitive value".
run "github_fanout_survives_sensitive_secrets" {
  command = plan

  variables {
    enable_mesh               = true
    enable_github_integration = true
    netbird_api_token         = "test-token"
    github_token              = "test-gh-token"
  }

  override_data {
    target          = module.github_org_repos_config[0].data.github_organization.org
    override_during = plan
    values = {
      repositories = ["org-404/cms-hugo"]
    }
  }

  # The plan completing IS the regression proof: a sensitive for_each map
  # fails the run before any assertion. The output pins the fan-out target.
  assert {
    condition     = contains(module.github_org_repos_config[0].repositories, "cms-hugo")
    error_message = "repo secrets must fan out to cms-hugo with the mesh on (sensitive for_each regression)."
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
