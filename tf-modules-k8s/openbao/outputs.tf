output "namespace" {
  value = kubernetes_namespace_v1.openbao.metadata[0].name
}

# the chart fullname equals the release name (it contains the chart name)
output "service_name" {
  description = "ClusterIP Service the NetBird reverse proxy dials (paas layer admin_services)"
  value       = "openbao"
}

output "service_port" {
  value = 8200
}

output "connection" {
  description = "What the apps layer needs to write the contents: mesh API address and the bootstrap userpass admin (terraform-admin policy: mounts, policies, the OIDC method and the entries). Sensitive."
  sensitive   = true
  value = {
    address  = "https://${var.mesh_host}"
    username = "admin"
    password = random_password.admin.result
  }

  depends_on = [helm_release.openbao]
}
