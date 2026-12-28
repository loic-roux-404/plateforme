output "ui_url" {
  description = "Credential view: sign in with OIDC on the mesh (ops team), values masked with a copy button"
  value       = "https://${var.mesh_host}/ui/"
}

output "mount_path" {
  description = "KV v2 mount holding one entry per service"
  value       = var.mount
}
