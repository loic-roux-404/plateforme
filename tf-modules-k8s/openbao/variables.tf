variable "namespace" {
  description = "Namespace of the OpenBao server"
  type        = string
  default     = "openbao"
}

variable "chart_version" {
  description = "openbao-helm chart version (0.30.9 ships OpenBao v2.7.4)"
  type        = string
  default     = "0.30.9"
}

variable "mesh_host" {
  description = "Mesh hostname the NetBird reverse proxy serves (openbao.mesh.<paas_base_domain>). api_addr and the OIDC redirect URIs are built from it; there is no public ingress."
  type        = string

  validation {
    condition     = length(var.mesh_host) > 0
    error_message = "mesh_host is required: the UI and the Dex callback are addressed by the mesh hostname."
  }
}

variable "storage_size" {
  description = "Size of the data PVC. The store holds a handful of KV entries, not application data."
  type        = string
  default     = "1Gi"
}

variable "storage_class" {
  description = "StorageClass of the data PVC. null = the cluster default (longhorn)."
  type        = string
  default     = null
}
