output "namespace" {
  value = kubernetes_namespace_v1.netbird.metadata[0].name
}

output "cluster_domain" {
  description = "Account-cluster base domain; built-in service domains are {sub}.{cluster_domain}"
  value       = var.domain
}

output "deployment" {
  description = "Reverse-proxy services must wait for this pod before the cluster reports Private"
  value       = kubernetes_deployment_v1.proxy.metadata[0].name
}
