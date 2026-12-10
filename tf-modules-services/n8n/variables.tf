variable "n8n_hostname" {
  type = string
}

variable "n8n_version" {
  description = "community-charts/n8n chart version — see https://artifacthub.io/packages/helm/community-charts/n8n"
  type        = string
  default     = "1.24.43"
}

variable "cert_manager_cluster_issuer" {
  type = string
}

variable "ingress_annotations" {
  description = "Gate annotations of the admin Ingress (the NetBird mesh source-range allowlist)"
  type        = map(string)
  default     = {}
}

variable "mesh_host" {
  description = "Admin UI host inside the mesh zone; empty keeps the single public Ingress"
  type        = string
  default     = ""
}

variable "public_paths" {
  description = "Paths kept on the public host when mesh_host is set (webhooks/forms carry their own auth)"
  type        = list(string)
  default     = ["/webhook", "/webhook-waiting", "/form", "/form-waiting"]
}

variable "k8s_ingress_class" {
  type    = string
  default = "nginx"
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
  default = "local-path"
}

variable "n8n_persistence_size" {
  default = "128Mi"
}

variable "postgres_persistence_size" {
  default = "512Mi"
}

variable "valkey_persistence_size" {
  default = "256Mi"
}
