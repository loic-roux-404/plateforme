variable "postgresql_version" {
  default = "18.12.20"
}

variable "postgres_namespace" {
  default = "postgresql"
}

variable "postgres_db" {
  type = string
}

variable "postgres_user" {
  type    = string
  default = "app"
}

variable "postgres_service_name" {
  default = "postgresql"
}

variable "postgres_storage_class" {
  default = "local-path"
}

variable "postgres_persistence_size" {
  default = "512Mi"
}

# bitnami initdbScripts: filename -> SQL, run as the postgres superuser on
# FIRST init only (empty PGDATA). Existing PVCs never re-run these.
variable "postgres_initdb_scripts" {
  type    = map(string)
  default = {}
}
