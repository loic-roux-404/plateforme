output "ci_setup_key" {
  sensitive   = true
  description = "Ephemeral NetBird setup key for CI runners (null when disabled)."
  value       = var.enabled ? netbird_setup_key.ci[0].key : null
}

output "mesh_domain" {
  description = "Mesh DNS zone: mesh.<base_domain>. Service domains are {sub}.{mesh_domain}."
  value       = local.mesh_domain
}

output "service_names" {
  description = "Admin surfaces fronted as NetBird-Only reverse-proxy services."
  value       = keys(restful_resource.admin_service)
}

output "proxy_namespace" {
  description = "Namespace of the BYOP reverse-proxy pod (null when disabled)."
  value       = var.enabled ? module.netbird_proxy[0].namespace : null
}