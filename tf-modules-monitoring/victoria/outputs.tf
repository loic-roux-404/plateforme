output "namespace" {
  description = "Namespace of the observability stack"
  value       = kubernetes_namespace_v1.monitoring.metadata[0].name
}

output "metrics_service" {
  description = "VictoriaMetrics Service (query API, port 8428; Perses proxies it)"
  value       = local.metrics_service
}

output "perses_service" {
  description = "Perses Service (metrics dashboards UI, port 8080)"
  value       = "perses"
}

output "logs_service" {
  description = "VictoriaLogs Service (ingest/query API, port 9428; Perses proxies queries, journald posts directly)"
  value       = local.logs_service
}

output "alertmanager_service" {
  description = "Alertmanager Service (port 9093)"
  value       = local.alertmanager_service
}

output "alert_receiver" {
  description = "Active Alertmanager route receiver: discord when a webhook URL is set, blackhole otherwise"
  value       = local.alertmanager_config.route.receiver
  # the config local carries the sensitive webhook URL; Terraform taints the
  # whole expression, the receiver name itself is not secret
  sensitive = true
}

output "logs_cluster_ip" {
  description = "Fixed VictoriaLogs ClusterIP; the NixOS journald uploader posts to http://<ip>:9428/insert/journald"
  value       = var.logs_cluster_ip
}
