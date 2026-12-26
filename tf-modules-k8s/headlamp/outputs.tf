output "viewer_token" {
  description = "Headlamp login token, cluster-admin (paste it on the login page)."
  sensitive   = true
  value       = kubernetes_secret_v1.viewer_token.data["token"]
}
