# Plan-level proof of the two ingress modes without a cluster. The chart
# values are asserted through local.generated_values: the random_passwords
# feed other keys, so helm_release values would be unknown at plan time.
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}

run "off_mode_keeps_single_public_ingress" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp-relay"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
  }

  assert {
    condition     = length(local.generated_values.ingress.hosts[0].paths) == 1
    error_message = "off mode must keep exactly one public path"
  }

  assert {
    condition     = local.generated_values.ingress.hosts[0].paths[0].path == "/"
    error_message = "off mode must keep the root path on the public host"
  }

  assert {
    condition     = local.generated_values.ingress.hosts[0].paths[0].pathType == "Prefix"
    error_message = "every chart ingress path needs pathType"
  }

  assert {
    condition     = local.generated_values.ingress.className == "nginx"
    error_message = "the chart key is className, not class"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/rewrite-target"] == null
    error_message = "the chart default rewrite-target: / must be nulled or the public API is rewritten to Studio"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["cert-manager.io/cluster-issuer"] == "letsencrypt-prod"
    error_message = "the public ingress must keep the cert-manager issuer"
  }

  assert {
    condition     = length(kubernetes_ingress_v1.supabase_admin) == 0
    error_message = "off mode must not create the admin ingress"
  }
}

run "mesh_mode_splits_public_and_admin" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp-relay"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
    mesh_host                   = "supabase.mesh.example.com"
    ingress_annotations = {
      "nginx.ingress.kubernetes.io/allowlist-source-range" = "100.64.0.0/10"
      "nginx.ingress.kubernetes.io/whitelist-source-range" = "100.64.0.0/10"
    }
  }

  assert {
    condition = tolist([for p in local.generated_values.ingress.hosts[0].paths : p.path]) == tolist([
      "/auth/v1",
      "/rest/v1",
      "/storage/v1",
      "/realtime/v1",
      "/functions/v1",
    ])
    error_message = "the public host must carry exactly the public API paths"
  }

  assert {
    condition     = !contains([for p in local.generated_values.ingress.hosts[0].paths : p.path], "/")
    error_message = "the root path on the public host would reopen the Studio"
  }

  assert {
    condition     = alltrue([for p in local.generated_values.ingress.hosts[0].paths : p.pathType == "Prefix"])
    error_message = "every public path needs pathType = Prefix"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/rewrite-target"] == null
    error_message = "the chart default rewrite-target: / must stay nulled in mesh mode"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-body-size"] == "50m"
    error_message = "storage uploads need a larger proxy body size"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-read-timeout"] == "3600"
    error_message = "Realtime needs a long proxy read timeout"
  }

  assert {
    condition     = !contains(keys(local.generated_values.ingress.annotations), "nginx.ingress.kubernetes.io/allowlist-source-range")
    error_message = "the public API routes must not carry the mesh allowlist"
  }

  assert {
    condition     = length(kubernetes_ingress_v1.supabase_admin) == 1
    error_message = "mesh mode must create the admin ingress"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].rule[0].host == "supabase.mesh.example.com"
    error_message = "the admin ingress must use the mesh host"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].rule[0].http[0].path[0].path == "/"
    error_message = "the admin ingress must route the Studio at /"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].rule[0].http[0].path[0].path_type == "Prefix"
    error_message = "the admin ingress path needs pathType = Prefix"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].rule[0].http[0].path[0].backend[0].service[0].name == "supabase-supabase-kong"
    error_message = "the admin ingress must target the Kong Service (release + nameOverride)"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].rule[0].http[0].path[0].backend[0].service[0].port[0].number == 8000
    error_message = "the admin ingress must target Kong port 8000"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].spec[0].tls[0].secret_name == "supabase.mesh.example.com-tls"
    error_message = "the admin ingress must own its TLS secret (never the public one)"
  }

  assert {
    condition     = kubernetes_ingress_v1.supabase_admin[0].metadata[0].annotations["nginx.ingress.kubernetes.io/allowlist-source-range"] == "100.64.0.0/10"
    error_message = "the admin ingress must carry the mesh allowlist"
  }
}
