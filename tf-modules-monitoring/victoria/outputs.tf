output "namespace" {
  description = "Namespace of the observability stack"
  value       = kubernetes_namespace_v1.monitoring.metadata[0].name
}

output "metrics_service" {
  description = "VictoriaMetrics Service (vmui at /vmui, port 8428)"
  value       = local.metrics_service
}

output "logs_service" {
  description = "VictoriaLogs Service (log UI at /select/vmui, port 9428)"
  value       = local.logs_service
}

output "alertmanager_service" {
  description = "Alertmanager Service (port 9093)"
  value       = local.alertmanager_service
}

output "logs_cluster_ip" {
  description = "Fixed VictoriaLogs ClusterIP; the NixOS journald uploader posts to http://<ip>:9428/insert/journald"
  value       = var.logs_cluster_ip
}
