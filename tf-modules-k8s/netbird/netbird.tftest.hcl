# Plan-level proof of the NetBird-Only gate without a cluster: every admin
# surface is a private reverse-proxy service with the right access groups,
# the mesh zone and node records are code-managed, and the CI setup key
# exists. The catalog (which app, which gate) is the caller's; here it
# mirrors tf-root-paas.
mock_provider "kubernetes" {}
mock_provider "netbird" {}
mock_provider "restful" {}
mock_provider "time" {}

# kubernetes_manifest (proxy certificate) builds a REST client during plan
# even under the mock provider, and a standalone module has no provider
# config; override the resource instead (the root test plans it for real
# against its configured mock provider).
override_resource {
  target          = module.netbird_proxy[0].kubernetes_manifest.proxy_certificate
  override_during = plan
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

variables {
  enabled       = true
  base_domain   = "kube.test"
  ops_peers     = ["test-mac-peer"]
  node_hostname = "node"
  issuer_name   = "letsencrypt-acme-issuer"
  admin_services = {
    longhorn = { host = "longhorn-frontend.longhorn-system.svc.cluster.local", port = 80 }
    windmill = { host = "windmill-app.windmill.svc.cluster.local", port = 8000, access = "all" }
    n8n      = { host = "n8n.n8n.svc.cluster.local", port = 5678 }
    supabase = { host = "supabase-supabase-kong.supabase.svc.cluster.local", port = 8000, access = "all" }
    litellm  = { host = "litellm.litellm.svc.cluster.local", port = 4000, access = "all" }
  }
}

run "reverse_proxy_is_the_only_gate" {
  command = plan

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
      length(s.body.targets) == 1 && s.body.targets[0].target_type == "cluster" && s.body.targets[0].options.direct_upstream == true
    ])
    error_message = "admin targets must be the proxy cluster with direct_upstream (no mesh routing, no ingress)."
  }

  assert {
    condition     = length(netbird_dns_zone.mesh) == 1 && length(netbird_group.ops) == 1
    error_message = "the mesh zone and the ops group must be managed here (the operator module is gone)."
  }

  assert {
    condition     = length(module.netbird_proxy) == 1
    error_message = "the BYOP proxy pod must be deployed when enabled."
  }

  assert {
    condition     = length(netbird_setup_key.ci) == 1
    error_message = "the CI setup key must be created when enabled."
  }

  # A CI apply joins the mesh with this key before it can run the layer that
  # rotates it: the default lifetime must stay what it was (24h).
  assert {
    condition     = netbird_setup_key.ci[0].expiry_seconds == 86400
    error_message = "the CI setup key defaults to a 24-hour lifetime."
  }
}

# Node-hosted upstream: the T3 Code worker runs code as the node's admin
# user, so its mesh front is ops-only and dials the node address directly.
run "t3_node_upstream_is_ops_only" {
  command = plan

  variables {
    admin_services = {
      longhorn = { host = "longhorn-frontend.longhorn-system.svc.cluster.local", port = 80 }
      windmill = { host = "windmill-app.windmill.svc.cluster.local", port = 8000, access = "all" }
      n8n      = { host = "n8n.n8n.svc.cluster.local", port = 5678 }
      supabase = { host = "supabase-supabase-kong.supabase.svc.cluster.local", port = 8000, access = "all" }
      litellm  = { host = "litellm.litellm.svc.cluster.local", port = 4000, access = "all" }
      t3       = { host = "10.42.1.0", port = 3773, ui_port = 3774, access = "ops" }
    }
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
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k != "t3" || (
        length(s.body.targets) == 2 &&
        s.body.targets[1].path == "/pairing/" &&
        s.body.targets[1].port == 3774 &&
        s.body.targets[1].options.direct_upstream == true &&
        !contains(keys(s.body.targets[1].options), "path_rewrite")
      )
    ])
    error_message = "the existing t3 host must route /pairing/ to the mint service with prefix stripping."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k == "t3" || (contains(["windmill", "supabase", "litellm"], k) ? length(s.body.access_groups) == 1 : length(s.body.access_groups) == 2)
    ])
    error_message = "the five admin UIs keep their gates when the t3 worker is on."
  }
}

run "ops_peer_names_resolve_to_ids" {
  command = plan

  variables {
    ops_peers      = []
    ops_peer_names = ["test-mac"]
  }

  override_data {
    target          = data.netbird_peers.ops["test-mac"]
    override_during = plan
    values = {
      ids = ["test-mac-peer"]
    }
  }

  assert {
    condition     = length(netbird_group.ops[0].peers) == 1 && contains(netbird_group.ops[0].peers, "test-mac-peer")
    error_message = "a machine name must resolve to its peer id in the ops group."
  }
}

run "ambiguous_peer_name_is_rejected" {
  command = plan

  variables {
    ops_peers      = []
    ops_peer_names = ["test-mac"]
  }

  override_data {
    target          = data.netbird_peers.ops["test-mac"]
    override_during = plan
    values = {
      ids = ["stale-peer", "fresh-peer"]
    }
  }

  expect_failures = [netbird_group.ops[0]]
}

# Operator desktop upstream: a machine running the NetBird client. A Proxy
# Cluster target with direct_upstream dials the proxy's OWN host stack, which
# has no route into the mesh, so the desktop must be a peer target instead.
run "desktop_is_a_peer_target_not_a_direct_upstream" {
  command = plan

  variables {
    admin_services = {
      longhorn = { host = "longhorn-frontend.longhorn-system.svc.cluster.local", port = 80 }
      mac      = { peer = "test-mac", port = 3773, ui_port = 3774, access = "ops" }
    }
  }

  override_data {
    target          = data.netbird_peers.service_peer["mac"]
    override_during = plan
    values = {
      ids = ["test-mac-peer"]
    }
  }

  assert {
    condition     = length(restful_resource.admin_service) == 2
    error_message = "the desktop adds one NetBird-Only service to the admin UI."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k != "mac" || (
        length(s.body.targets) == 2 &&
        s.body.targets[0].target_type == "peer" &&
        s.body.targets[0].target_id == "test-mac-peer" &&
        s.body.targets[0].port == 3773 &&
        s.body.targets[0].options.path_rewrite == "preserve" &&
        !contains(keys(s.body.targets[0].options), "direct_upstream")
      )
    ])
    error_message = "the desktop must be a peer target resolved to its peer id, routed through the proxy's embedded NetBird client (no direct_upstream)."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k != "mac" || (
        s.body.targets[1].target_type == "peer" &&
        s.body.targets[1].target_id == "test-mac-peer" &&
        s.body.targets[1].path == "/pairing/" &&
        s.body.targets[1].port == 3774 &&
        !contains(keys(s.body.targets[1].options), "path_rewrite") &&
        !contains(keys(s.body.targets[1].options), "direct_upstream")
      )
    ])
    error_message = "the desktop /pairing/ route must be a peer target on the mint port with prefix stripping (the page runs on the Mac itself)."
  }

  assert {
    condition = alltrue([
      for k, s in restful_resource.admin_service :
      k != "mac" || length(s.body.access_groups) == 1
    ])
    error_message = "the desktop T3 worker runs code as the operator's user: ops-only gate."
  }
}

run "ci_key_lifetime_must_outlive_rotation" {
  command = plan

  # lifetime is valid on its own (24 >= the floor); only the rotation rule trips.
  variables {
    ci_rotation_hours     = 48
    ci_key_lifetime_hours = 24
  }

  expect_failures = [var.ci_rotation_hours]
}

run "ci_key_lifetime_has_a_floor" {
  command = plan

  # rotation is valid on its own (1 < lifetime); only the lifetime floor trips.
  variables {
    ci_rotation_hours     = 1
    ci_key_lifetime_hours = 6
  }

  expect_failures = [var.ci_key_lifetime_hours]
}

run "ci_key_lifetime_is_configurable" {
  command = plan

  variables {
    ci_key_lifetime_hours = 168
  }

  assert {
    condition     = netbird_setup_key.ci[0].expiry_seconds == 604800
    error_message = "ci_key_lifetime_hours must drive the CI setup key lifetime (168h = 604800s)."
  }
}

run "disabled_creates_nothing" {
  command = plan

  variables {
    enabled        = false
    admin_services = {}
  }

  assert {
    condition     = length(restful_resource.admin_service) == 0 && length(netbird_setup_key.ci) == 0 && length(module.netbird_proxy) == 0
    error_message = "disabled: no services, no CI key, no proxy pod."
  }

  assert {
    condition     = output.ci_setup_key == null && output.proxy_namespace == null
    error_message = "disabled: sensitive outputs stay null."
  }
}