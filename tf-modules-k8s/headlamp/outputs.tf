output "viewer_token" {
  description = "Read-only Headlamp login token (paste it on the login page)."
  sensitive   = true
  value       = kubernetes_secret_v1.viewer_token.data["token"]
}
