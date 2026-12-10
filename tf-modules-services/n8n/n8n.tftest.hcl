# Plan-level proof of the two ingress modes without a cluster: the chart
# values are rendered by the module, so we assert on them and on the
# hand-written admin Ingress.
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}

override_module {
  target = module.valkey
  outputs = {
    valkey_service_name       = "n8n-valkey"
    valkey_service_cluster_ip = "10.0.0.10"
    valkey_service_port       = 6379
  }
}

override_module {
  target = module.n8n_postgres
  outputs = {
    postgres_service_name = "n8n-postgres"
    postgres_db           = "n8n"
    postgres_user         = "n8n"
    postgres_password     = "test"
  }
}

# the encryption key feeds the chart values; pin it so the plan is known
override_resource {
  target          = random_password.n8n_encryption_key
  override_during = plan
  values = {
    result = "test-encryption-key"
  }
}

run "off_mode_keeps_single_public_ingress" {
  command = plan

  variables {
    n8n_hostname                = "n8n.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    ingress_annotations = {
      "nginx.ingress.kubernetes.io/allowlist-source-range" = "10.0.0.0/8"
    }
  }

  assert {
    condition     = length(local.n8n_helm_values.ingress.hosts[0].paths) == 1
    error_message = "off mode must keep exactly one public path"
  }

  assert {
    condition     = local.n8n_helm_values.ingress.hosts[0].paths[0].path == "/"
    error_message = "off mode must keep the root path on the public host"
  }

  assert {
    condition     = local.n8n_helm_values.ingress.hosts[0].paths[0].pathType == "Prefix"
    error_message = "every chart ingress path needs pathType"
  }

  assert {
    condition     = local.n8n_helm_values.ingress.annotations["nginx.ingress.kubernetes.io/allowlist-source-range"] == "10.0.0.0/8"
    error_message = "off mode must keep the gate annotations on the public ingress"
  }

  assert {
    condition     = local.n8n_helm_values.main.editorBaseUrl == ""
    error_message = "off mode must let the chart derive N8N_EDITOR_BASE_URL"
  }

  assert {
    condition     = length(kubernetes_ingress_v1.n8n_admin) == 0
    error_message = "off mode must not create the admin ingress"
  }
}

run "mesh_mode_splits_public_and_admin" {
  command = plan

  variables {
    n8n_hostname                = "n8n.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    mesh_host                   = "n8n.mesh.example.com"
    ingress_annotations = {
      "nginx.ingress.kubernetes.io/allowlist-source-range" = "100.64.0.0/10"
      "nginx.ingress.kubernetes.io/whitelist-source-range" = "100.64.0.0/10"
    }
  }

  assert {
    condition = tolist([for p in local.n8n_helm_values.ingress.hosts[0].paths : p.path]) == tolist([
      "/webhook",
      "/webhook-waiting",
      "/form",
      "/form-waiting",
    ])
    error_message = "the public host must carry exactly the public paths"
  }

  assert {
    condition     = !contains([for p in local.n8n_helm_values.ingress.hosts[0].paths : p.path], "/")
    error_message = "the root path on the public host would reopen the admin UI"
  }

  assert {
    condition     = alltrue([for p in local.n8n_helm_values.ingress.hosts[0].paths : p.pathType == "Prefix"])
    error_message = "every public path needs pathType = Prefix"
  }

  assert {
    condition     = !contains(keys(local.n8n_helm_values.ingress.annotations), "nginx.ingress.kubernetes.io/allowlist-source-range")
    error_message = "the public routes must not carry the mesh allowlist"
  }

  assert {
    condition     = !contains(keys(local.n8n_helm_values.ingress.annotations), "nginx.ingress.kubernetes.io/auth-url")
    error_message = "the public routes must not carry an auth-url gate"
  }

  assert {
    condition     = length(kubernetes_ingress_v1.n8n_admin) == 1
    error_message = "mesh mode must create the admin ingress"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].rule[0].host == "n8n.mesh.example.com"
    error_message = "the admin ingress must use the mesh host"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].rule[0].http[0].path[0].path == "/"
    error_message = "the admin ingress must route the editor at /"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].rule[0].http[0].path[0].path_type == "Prefix"
    error_message = "the admin ingress path needs pathType = Prefix"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].rule[0].http[0].path[0].backend[0].service[0].name == "n8n"
    error_message = "the admin ingress must target the chart Service (release == chart name)"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].rule[0].http[0].path[0].backend[0].service[0].port[0].number == 5678
    error_message = "the admin ingress must target port 5678"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].spec[0].tls[0].secret_name == "n8n.mesh.example.com-tls"
    error_message = "the admin ingress must own its TLS secret"
  }

  assert {
    condition     = kubernetes_ingress_v1.n8n_admin[0].metadata[0].annotations["nginx.ingress.kubernetes.io/allowlist-source-range"] == "100.64.0.0/10"
    error_message = "the admin ingress must carry the mesh allowlist"
  }

  assert {
    condition     = local.n8n_helm_values.main.editorBaseUrl == "https://n8n.mesh.example.com/"
    error_message = "the editor must be advertised on the mesh host"
  }

  assert {
    condition     = local.n8n_helm_values.main.extraEnvVars.N8N_WEBHOOK_URL == "https://n8n.example.com/"
    error_message = "main must advertise the public webhook URL"
  }

  assert {
    condition     = local.n8n_helm_values.main.extraEnvVars.N8N_PROXY_HOPS == "1"
    error_message = "main must set N8N_PROXY_HOPS behind the ingress controller"
  }

  assert {
    condition     = local.n8n_helm_values.worker.extraEnvVars.N8N_WEBHOOK_URL == "https://n8n.example.com/"
    error_message = "worker must advertise the public webhook URL"
  }

  assert {
    condition     = local.n8n_helm_values.worker.extraEnvVars.N8N_PROXY_HOPS == "1"
    error_message = "worker must set N8N_PROXY_HOPS behind the ingress controller"
  }
}
