# Plan-level proof of the public ingress without a cluster. The chart values
# are asserted through local.generated_values: the random_passwords feed
# other keys, so helm_release values would be unknown at plan time. Studio
# is served by the NetBird reverse proxy (paas layer) dialing the Kong
# Service — this module renders no admin Ingress at all.
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}

run "public_ingress_carries_only_api_paths" {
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
    condition     = local.generated_values.ingress.className == "nginx"
    error_message = "the chart key is className, not class; the public ingress keeps the public class"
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
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-body-size"] == "50m"
    error_message = "storage uploads need a larger proxy body size"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-read-timeout"] == "3600"
    error_message = "Realtime needs a long proxy read timeout"
  }

  assert {
    condition     = !contains(keys(local.generated_values.ingress.annotations), "nginx.ingress.kubernetes.io/allowlist-source-range")
    error_message = "the source-IP allowlist was removed: NetBird is the gate"
  }

  assert {
    condition     = local.kong_service_name == "supabase-supabase-kong"
    error_message = "the reverse-proxy target (paas layer) dials this Kong Service name — release + nameOverride"
  }
}
