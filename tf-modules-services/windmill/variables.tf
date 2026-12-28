variable "chart_version" {
  description = "Windmill Helm chart version."
  default     = "4.0.367"
}

variable "mesh_host" {
  description = "Mesh hostname served by the NetBird reverse proxy — pins Windmill BASE_URL"
  type        = string

  validation {
    condition     = var.mesh_host != ""
    error_message = "mesh_host is required: the Windmill UI must live on the mesh host behind the NetBird reverse proxy."
  }
}

variable "storage_class" {
  description = "StorageClass for the Windmill and embedded PostgreSQL PVCs."
  default     = "local-path"
}

variable "postgres_persistence_size" {
  description = "Size of the embedded PostgreSQL data PVC."
  default     = "512Mi"
}

variable "enable_extra" {
  description = "windmill-extra pod (LSP code completion, multiplayer editing, debugger) — off by default to fit the local VM. Also gates the public websocket ingress."
  type        = bool
  default     = false
}

variable "ws_public_host" {
  description = "Public hostname of the websocket ingress (LSP + debugger). The mesh UI reaches it through the ws_base_url instance setting. Empty disables the ingress."
  type        = string
  default     = ""
}

variable "cert_manager_cluster_issuer" {
  description = "ClusterIssuer that issues the websocket ingress TLS certificate"
  type        = string
  default     = ""
}

variable "k8s_ingress_class" {
  description = "Public ingress class for the websocket ingress"
  type        = string
  default     = "nginx"
}

variable "superadmin_secret" {
  description = "SUPERADMIN_SECRET for the windmill server pod; the same value authenticates the restful provider in tf-root-apps as a full superadmin."
  type        = string
  sensitive   = true
}

variable "litellm_base_url" {
  description = "OpenAI-compatible base URL of the shared LiteLLM gateway (in-cluster Service). Empty disables the AI wiring: no customai resource, no ai_config."
  type        = string
  default     = ""
}

variable "litellm_api_key" {
  description = "LiteLLM master key. Stored as the secret variable u/admin/litellm_master_key; the customai resource references it as $var, never inline."
  type        = string
  sensitive   = true
  default     = ""
}

variable "oidc_client" {
  description = "Dex OIDC client for SSO (paas layer client id 'windmill'): null keeps password login as the only method. issuer is the Dex base URL; endpoints are <issuer>/auth, /token, /userinfo."
  type = object({
    client_id     = string
    client_secret = string
    issuer        = string
  })
  sensitive = true
  default   = null
}

variable "app_resources" {
  description = "CPU/memory requests and limits for the Windmill app (server) pod"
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
    # both cpu and memory must be set: a null optional attribute survives
    # yamlencode as `cpu: null`, which the apiserver decodes as a 0 limit
    limits = { cpu = "1", memory = "1Gi" }
  }
}

variable "worker_resources" {
  description = "CPU/memory requests and limits for the default worker group pods"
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
    limits   = { cpu = "1", memory = "1Gi" }
  }
}
