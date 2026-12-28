variable "namespace" {
  type        = string
  description = "Namespace where MongoDB will be deployed"
}

variable "name" {
  description = "Helm release name for MongoDB."
  type        = string
  default     = "mongodb"
}

variable "chart_version" {
  description = "Bitnami MongoDB Helm chart version."
  type        = string
  default     = "20.0.20"
}

variable "replicaset" {
  description = "Force replicaset architecture even with replica_count 1 (MongoDB change streams need a replicaset)"
  type        = bool
  default     = false
}

variable "replica_count" {
  description = "Number of MongoDB replicas."
  type        = number
  default     = 1
}

variable "mongodb_storage_class" {
  description = "StorageClass for the MongoDB data PVC."
  type        = string
  default     = "local-path"
}

variable "mongodb_persistence_size" {
  description = "Size of the MongoDB data PVC."
  type        = string
  default     = "512Mi"
}

variable "mongodb_resource_preset" {
  description = "Bitnami resource preset name (none/nano/micro/small/medium/large/xlarge/2xlarge)."
  type        = string
  default     = "small"

  validation {
    condition     = contains(["none", "nano", "micro", "small", "medium", "large", "xlarge", "2xlarge"], var.mongodb_resource_preset)
    error_message = "mongodb_resource_preset must be one of: none, nano, micro, small, medium, large, xlarge, 2xlarge"
  }
}
