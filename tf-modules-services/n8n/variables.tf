variable "n8n_hostname" {
  description = "Public hostname of the n8n webhook/editor ingress."
  type        = string
}

variable "n8n_version" {
  description = "community-charts/n8n chart version — see https://artifacthub.io/packages/helm/community-charts/n8n"
  type        = string
  default     = "1.24.43"
}

variable "cert_manager_cluster_issuer" {
  description = "cert-manager ClusterIssuer that issues the ingress TLS certificate."
  type        = string
}

variable "mesh_host" {
  description = "Admin UI host inside the mesh zone (required: the editor is never public). Served by the NetBird reverse proxy; pins editorBaseUrl."
  type        = string

  validation {
    condition     = var.mesh_host != ""
    error_message = "mesh_host is required: the n8n editor must live on the mesh host behind the NetBird reverse proxy."
  }
}

variable "public_paths" {
  description = "Paths kept on the public host when mesh_host is set (webhooks/forms carry their own auth)"
  type        = list(string)
  default     = ["/webhook", "/webhook-waiting", "/form", "/form-waiting"]
}

variable "k8s_ingress_class" {
  description = "Ingress class for the n8n ingress."
  type        = string
  default     = "nginx"
}

variable "n8n_resources" {
  description = "CPU/memory requests and limits for the n8n main node"
  type = object({
    requests = optional(object({
      cpu    = optional(string)
      memory = optional(string)
    }))
    limits = optional(object({
      cpu    = optional(string)
      memory = optional(string)
    }))
  })
  default = {
    requests = { cpu = "100m", memory = "256Mi" }
    # must clear the 1024MB node heap (see taskRunners.nodeOptions) + v8 overhead
    limits = { cpu = "500m", memory = "1536Mi" }
  }
}

variable "storage_class" {
  description = "StorageClass for the n8n, PostgreSQL and Valkey PVCs."
  default     = "local-path"
}

variable "n8n_persistence_size" {
  description = "Size of the n8n data PVC."
  default     = "128Mi"
}

variable "postgres_persistence_size" {
  description = "Size of the embedded PostgreSQL data PVC."
  default     = "512Mi"
}

variable "valkey_persistence_size" {
  description = "Size of the embedded Valkey data PVC."
  default     = "256Mi"
}
