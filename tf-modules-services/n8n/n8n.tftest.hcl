# Plan-level proof of the public/admin split without a cluster: the chart
# values are rendered by the module, so we assert on them. The editor is
# never public (mesh_host required, editorBaseUrl pinned to it); the mesh
# host is served by the NetBird reverse proxy in the paas layer — this module
# renders no admin Ingress at all.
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

run "no_mesh_host_is_rejected" {
  command = plan

  variables {
    n8n_hostname                = "n8n.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    mesh_host                   = ""
  }

  expect_failures = [var.mesh_host]
}

run "mesh_mode_splits_public_and_admin" {
  command = plan

  variables {
    n8n_hostname                = "n8n.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    mesh_host                   = "n8n.mesh.example.com"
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
    error_message = "the source-IP allowlist was removed: NetBird is the gate"
  }

  assert {
    condition     = local.n8n_helm_values.ingress.className == "nginx"
    error_message = "the public chart ingress must keep the public class"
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
