variable "metrics_server_version" {
  description = "metrics-server Helm chart version."
  default     = "7.4.12"
}

variable "insecure_skip_tls_verify" {
  description = "Skip TLS verification of the kubelet serving certificates (self-signed on RKE2)."
  default     = true
}
