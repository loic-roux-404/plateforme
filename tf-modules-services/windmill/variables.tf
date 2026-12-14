variable "chart_version" {
  default = "4.0.367"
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
  default = "local-path"
}

variable "postgres_persistence_size" {
  default = "512Mi"
}

variable "enable_extra" {
  description = "windmill-extra pod (LSP code completion, multiplayer editing, debugger) — off by default to fit the local VM"
  type        = bool
  default     = false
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
