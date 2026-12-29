variable "namespace" {
  description = "Namespace for the whole observability stack"
  type        = string
  default     = "monitoring"
}

variable "storage_class" {
  description = "StorageClass for the metrics and logs volumes"
  type        = string
  default     = "longhorn"
}

variable "retention" {
  description = "Retention for both VictoriaMetrics and VictoriaLogs (e.g. 14d, 1 = one month)"
  type        = string
  default     = "14d"
}

variable "metrics_storage_size" {
  description = "VictoriaMetrics volume size"
  type        = string
  default     = "10Gi"
}

variable "logs_storage_size" {
  description = "VictoriaLogs volume size"
  type        = string
  default     = "10Gi"
}

variable "logs_cluster_ip" {
  description = "Fixed ClusterIP for the VictoriaLogs Service: the NixOS journald uploader dials it from the host, where cluster DNS does not resolve"
  type        = string
  default     = "10.43.0.250"

  validation {
    condition     = can(cidrnetmask("${var.logs_cluster_ip}/32"))
    error_message = "logs_cluster_ip must be an IPv4 address inside the service CIDR."
  }
}

variable "stack_chart_version" {
  description = "victoria-metrics-k8s-stack chart version (operator, vmsingle, vmagent, vmalert, alertmanager, vlsingle, vlagent, exporters)"
  type        = string
  default     = "0.102.0"
}

variable "alert_chart_version" {
  description = "victoria-metrics-alert chart version for the second vmalert (LogsQL rules against VictoriaLogs)"
  type        = string
  default     = "0.56.0"
}

variable "perses_chart_version" {
  description = "perses helm chart version (metrics UI: dashboards with namespace/pod variable selects)"
  type        = string
  default     = "0.24.2"
}

variable "dex_namespace" {
  description = "Namespace of the Dex Service (telemetry scrape)"
  type        = string
  default     = "dex"
}

variable "alert_source_base_url" {
  description = "Operator-reachable base URL of the Perses UI (https://metrics.mesh.<domain>). When set, alert Source links open the Perses explore page with the alert's expression instead of the in-cluster vmalert pod. Null keeps vmalert's default pod-hostname link."
  type        = string
  default     = null
}

variable "alert_discord_webhook_url" {
  description = "Discord webhook URL for the Alertmanager discord receiver. Null keeps the blackhole receiver (nothing delivered). The URL itself is the credential: sensitive, never print."
  type        = string
  sensitive   = true
  default     = null
}
