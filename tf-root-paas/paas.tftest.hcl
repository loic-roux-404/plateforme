# Plan-level proof of the admin-UI gate without a cluster or a GitHub org:
# NetBird-Only reverse-proxy services are the only admin path (the internal
# ingress, the operator path, the source-IP allowlist and oauth2-proxy were
# all removed).
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "github" {}
# The aliased provider that publishes to the user-owned workflow repo.
mock_provider "github" {
  alias = "ci_extra"
}
mock_provider "aws" {}
mock_provider "time" {}
mock_provider "netbird" {}
mock_provider "http" {}
mock_provider "restful" {}
mock_provider "vault" {}
mock_provider "discord" {}

# The credential store reads back after it writes, so its values are unknown
# during a plan. Pin them: the store's own behaviour is tested in
# tf-modules-k8s/openbao-credentials, here the wiring is the subject.
override_module {
  target = module.openbao_credentials
  outputs = {
    values = {
      dex-clients = {
        "local-ops-team"              = "test-ops-secret"
        "apps-github-actions-staging" = "test-action-secret"
        windmill                      = "test-apps-secret"
        supabase                      = "test-apps-secret"
        openbao                       = "test-apps-secret"
      }
      github-actions = {}
      node-admin     = {}
    }
    generated_fields = []
  }
}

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

# The CI key is generated at apply time; pin it so the output wiring is
# assertable during the plan (creation itself: netbird module test).
override_resource {
  target          = module.netbird.netbird_setup_key.ci[0]
  override_during = plan
  values = {
    key = "test-ci-key"
  }
}

# The account cluster only exists after the BYOP proxy connects; pin the
# lookup so the service precondition is evaluable at plan time.
override_data {
  target          = module.netbird.data.netbird_reverse_proxy_clusters.mesh[0]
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
  target          = module.netbird.data.netbird_peers.node[0]
  override_during = plan
  values = {
    ids = ["test-node-peer"]
  }
}

override_data {
  target          = module.netbird.data.netbird_peer.node[0]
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

  # Resource-level gate proofs (token, ops peers, access groups, targets,
  # DNS records) live in tf-modules-k8s/netbird/netbird.tftest.hcl; here the
  # catalog wiring and the module boundary are the subject.
  assert {
    condition     = length(module.netbird.service_names) == 8
    error_message = "one NetBird-Only service per admin surface (longhorn, windmill, n8n, supabase, litellm, openbao, metrics, logs)."
  }

  assert {
    condition = (local.admin_services.metrics.access == "ops" && local.admin_services.logs.access == "ops" &&
    contains(local.mesh_services, "metrics.mesh") && contains(local.mesh_services, "logs.mesh"))
    error_message = "the observability UIs have no login and accept writes: ops group only, with the usual mesh host and cert SAN."
  }

  assert {
    condition     = local.admin_services.openbao.access == "ops_ci" && local.admin_services.openbao.port == 8200
    error_message = "the credential view holds every operator credential: ops/ci only, never mesh-wide."
  }

  assert {
    condition     = contains(local.mesh_services, "openbao.mesh") && contains(local.ingress_hosts_internals, "openbao.mesh.kube.test")
    error_message = "the openbao mesh host needs the proxy cert SAN and the CoreDNS rewrite like every admin host."
  }

  assert {
    condition     = module.netbird.proxy_namespace == "netbird"
    error_message = "the BYOP proxy pod must be deployed with the mesh on."
  }

  assert {
    condition     = module.netbird.mesh_domain == "mesh.kube.test"
    error_message = "the mesh zone must be mesh.<paas_base_domain>."
  }

  assert {
    condition     = !contains(local.mesh_services, "t3.mesh")
    error_message = "no worker, no t3 front: the t3 service needs enable_t3_worker."
  }

  assert {
    condition     = !contains([for c in module.dex[0].dex_clients : c.id], local.apps_team_name)
    error_message = "the oauth2-proxy static client (apps team) must be gone from Dex."
  }

  assert {
    condition     = length(module.dex[0].dex_clients) == 5
    error_message = "Dex must keep the ops, GitHub Actions, windmill, supabase and openbao clients."
  }

  assert {
    condition = contains([
      for c in module.dex[0].dex_clients : c.redirectURIs[0] if c.id == "openbao"
    ], "https://openbao.mesh.kube.test/ui/vault/auth/oidc/oidc/callback")
    error_message = "the openbao Dex client must redirect to the UI's OIDC callback on the mesh host."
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

# Node-hosted upstream: the T3 Code worker dials the node address directly.
# Mesh-wide by default (t3_mesh_wide) so every peer can share claude sessions;
# NetBird identity is the gate. t3_mesh_wide=false narrows it back to ops.
run "t3_worker_is_mesh_wide_behind_the_proxy" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_t3_worker  = true
  }

  assert {
    condition     = length(module.netbird.service_names) == 9 && contains(module.netbird.service_names, "t3")
    error_message = "the t3 worker adds one NetBird-Only service to the eight admin UIs."
  }

  assert {
    condition     = local.admin_services.t3.access == "all"
    error_message = "the t3 worker is mesh-wide (All group) by default so every peer can share sessions."
  }

  # Gate/target details: netbird module test, run t3_node_upstream_is_ops_only.
  assert {
    condition     = contains(local.mesh_services, "t3.mesh") && contains(local.ingress_hosts_internals, "t3.mesh.kube.test")
    error_message = "the t3 mesh host needs the proxy cert SAN and the CoreDNS rewrite like every admin host."
  }
}

run "t3_worker_ops_only_when_mesh_wide_off" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_t3_worker  = true
    t3_mesh_wide      = false
  }

  assert {
    condition     = local.admin_services.t3.access == "ops"
    error_message = "t3_mesh_wide=false must narrow the t3 worker back to the ops group."
  }
}

# Operator desktop (Mac) T3 worker: a mesh peer, fronted ops-only so the node
# can link back to it over HTTPS (t3 refuses plain-http links off-loopback).
run "t3_desktop_is_an_ops_only_peer_service" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_t3_worker  = true
    enable_t3_desktop = true
    t3_desktop_peer   = "Windows-8-Phone.local"
  }

  override_data {
    target          = module.netbird.data.netbird_peers.service_peer["mac"]
    override_during = plan
    values = {
      ids = ["test-mac-peer"]
    }
  }

  assert {
    condition     = length(module.netbird.service_names) == 10 && contains(module.netbird.service_names, "mac")
    error_message = "the desktop worker adds one NetBird-Only service to the eight admin UIs and the node worker."
  }

  assert {
    condition     = local.admin_services.mac.access == "ops" && local.admin_services.mac.peer == "Windows-8-Phone.local"
    error_message = "the desktop runs code as the operator's user: ops-only, targeted by peer name."
  }

  assert {
    condition     = local.admin_services.mac.ui_port == 3774
    error_message = "the desktop carries its own /pairing/ mint page port (client codes are minted on the Mac, not the node)."
  }

  assert {
    condition     = contains(local.mesh_services, "mac.mesh") && contains(local.ingress_hosts_internals, "mac.mesh.kube.test")
    error_message = "the desktop mesh host needs the proxy cert SAN and the CoreDNS rewrite like every mesh host."
  }
}

run "t3_desktop_needs_a_peer_name" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_t3_desktop = true
  }

  expect_failures = [var.t3_desktop_peer]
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
    enable_mesh                   = true
    enable_github_integration     = true
    netbird_api_token             = "test-token"
    github_token                  = "test-gh-token"
    netbird_ci_key_lifetime_hours = 168
    netbird_ci_extra_secret_owner = "loic-roux-404"
    netbird_ci_extra_secret_repos = ["plateforme"]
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

  # The repo hosting terraform-apply.yml is user-owned, outside the org, so it
  # is addressed through the aliased provider. It must receive the rotated CI
  # NetBird key from Terraform: a hand-set copy went stale and locked CI out.
  assert {
    condition     = contains(module.github_org_repos_config[0].secret_target_keys, "plateforme__NETBIRD_SETUP_KEY")
    error_message = "NETBIRD_SETUP_KEY must be published to the repo listed in netbird_ci_extra_secret_repos."
  }
}

run "ci_extra_secret_repos_need_an_owner" {
  command = plan

  variables {
    enable_mesh                   = true
    enable_github_integration     = false
    netbird_api_token             = "test-token"
    netbird_ci_extra_secret_repos = ["plateforme"]
  }

  expect_failures = [var.netbird_ci_extra_secret_repos]
}

# A CI apply joins the mesh with the CI key before it can run the paas layer
# that rotates it: the rotation interval must stay below the key lifetime.
run "ci_key_rotation_must_stay_below_lifetime" {
  command = plan

  variables {
    enable_mesh               = true
    enable_github_integration = false
    netbird_api_token         = "test-token"
    netbird_ci_rotation_hours = 24
  }

  expect_failures = [var.netbird_ci_rotation_hours]
}

run "ci_key_needs_only_the_mesh_and_the_token" {
  command = plan

  variables {
    enable_mesh               = true
    enable_github_integration = false
    netbird_api_token         = "test-token"
  }

  assert {
    condition     = module.netbird.ci_setup_key == "test-ci-key"
    error_message = "the CI key must be created without the GitHub integration."
  }

  assert {
    condition     = length(module.github_org_repos_config) == 0
    error_message = "no repo secret may be written without the GitHub integration."
  }
}

# Rollback path: turning the credential view off drops the server, its mesh
# service, its certificate SAN and its Dex client together. Contents already
# in the apps state need `state rm module.openbao_config[0]` first — the vault
# provider cannot authenticate to a server that is gone (docs/5-mesh-access.md).
run "openbao_off_removes_the_view" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    enable_openbao    = false
  }

  assert {
    condition     = length(module.openbao) == 0 && output.openbao == null
    error_message = "no server and no connection output when the credential view is off."
  }

  assert {
    condition     = length(module.netbird.service_names) == 7 && !contains(local.mesh_services, "openbao.mesh")
    error_message = "the mesh service and the certificate SAN must go with the server."
  }

  assert {
    condition     = length(module.dex[0].dex_clients) == 4
    error_message = "the openbao Dex client must go with the server."
  }
}

# Discord alerting: bot token + server ID provision the channel + webhook,
# and the provisioned URL feeds the Alertmanager discord receiver.
run "discord_provisioning_feeds_alertmanager" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    discord_bot_token = "test-bot-token"
    discord_server_id = "123456789012345678"
  }

  # The webhook URL is computed at apply time; pin it so the receiver wiring
  # is assertable during the plan (object creation: discord module test).
  override_module {
    target = module.discord
    outputs = {
      webhook_url = "https://discord.com/api/webhooks/123/test-token"
      channel_id  = "123456789012345678"
    }
  }

  assert {
    condition     = module.monitoring.alert_receiver == "discord"
    error_message = "the provisioned webhook URL must switch the Alertmanager route to the discord receiver (URL wiring itself: victoria module test)."
  }
}

run "discord_provisioning_needs_token_and_server" {
  command = plan

  variables {
    enable_mesh       = true
    netbird_api_token = "test-token"
    discord_bot_token = "test-bot-token"
  }

  assert {
    condition     = length(module.discord) == 0
    error_message = "without a server ID nothing is provisioned; alerts fall back to the manual URL or blackhole."
  }
}
