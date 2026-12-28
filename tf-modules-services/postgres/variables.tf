variable "postgresql_version" {
  description = "Bitnami PostgreSQL Helm chart version."
  default     = "18.12.20"
}

variable "postgres_namespace" {
  description = "Namespace PostgreSQL is deployed into."
  default     = "postgresql"
}

variable "postgres_db" {
  description = "Application database name created at init."
  type        = string
}

variable "postgres_user" {
  description = "Application database user created at init."
  type        = string
  default     = "app"
}

variable "postgres_service_name" {
  description = "Kubernetes Service name for PostgreSQL."
  default     = "postgresql"
}

variable "postgres_storage_class" {
  description = "StorageClass for the PostgreSQL data PVC."
  default     = "local-path"
}

variable "postgres_persistence_size" {
  description = "Size of the PostgreSQL data PVC."
  default     = "512Mi"
}

# bitnami initdbScripts: filename -> SQL, run as the postgres superuser on
# FIRST init only (empty PGDATA). Existing PVCs never re-run these.
variable "postgres_initdb_scripts" {
  type    = map(string)
  default = {}
}
