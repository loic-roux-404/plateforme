resource "random_password" "postgres_password" {
  length           = 16
  special          = true
  override_special = "_%@"
}

resource "helm_release" "postgresql" {
  name             = "postgresql"
  repository       = "oci://registry-1.docker.io/bitnamicharts"
  chart            = "postgresql"
  version          = var.postgresql_version
  namespace        = var.postgres_namespace
  create_namespace = true

  wait_for_jobs = true
  wait          = true
  timeout       = 300
  atomic        = true

  values = [
    yamlencode({
      fullnameOverride = var.postgres_service_name
      auth = {
        database = var.postgres_db
        username = var.postgres_user
        password = local.cred_password
      }
      primary = {
        # chart default nano preset (192Mi limit) OOMKills postgres under load
        resourcesPreset = "medium"
        persistence = {
          enabled        = true
          size           = var.postgres_persistence_size
          storageClass   = var.postgres_storage_class
          resourcePolicy = "delete"
        }
        # chart 18.x key (top-level initdbScripts is silently ignored).
        # scripts run over TCP as the superuser: without credentials psql
        # auth fails and postgresql_execute swallows the error silently.
        # password is only a render flag — the value comes from the chart
        # secret via secretKeyRef (existingSecret).
        initdb = {
          scripts           = var.postgres_initdb_scripts
          user              = "postgres"
          password          = "from-chart-secret"
          existingSecret    = var.postgres_service_name
          existingSecretKey = "postgres-password"
        }
      }
    })
  ]
}

# bitnami runs initdb scripts on FIRST init only (empty PGDATA). This Job
# re-runs the same chart ConfigMap against the live database whenever the
# script content changes, so existing PVCs converge too — scripts must be
# idempotent. Jobs are immutable: the content hash in the name makes terraform
# replace the Job on change. ON_ERROR_STOP surfaces failures the bitnami
# initdb path swallows.
resource "kubernetes_job_v1" "initdb" {
  count = length(var.postgres_initdb_scripts) > 0 ? 1 : 0

  metadata {
    name      = "${var.postgres_service_name}-init-${substr(sha256(jsonencode(var.postgres_initdb_scripts)), 0, 8)}"
    namespace = var.postgres_namespace
  }

  spec {
    backoff_limit = 2
    template {
      metadata {}
      spec {
        restart_policy = "Never"
        container {
          name              = "psql"
          image             = "bitnami/postgresql:latest"
          image_pull_policy = "IfNotPresent"
          command           = ["/bin/bash", "-ec", "for f in /scripts/*.sql; do psql -v ON_ERROR_STOP=1 -f \"$f\"; done"]

          env {
            name  = "PGHOST"
            value = var.postgres_service_name
          }
          env {
            name  = "PGUSER"
            value = "postgres"
          }
          env {
            name  = "PGDATABASE"
            value = var.postgres_db
          }
          env {
            name = "PGPASSWORD"
            value_from {
              secret_key_ref {
                name = var.postgres_service_name
                key  = "postgres-password"
              }
            }
          }

          volume_mount {
            name       = "scripts"
            mount_path = "/scripts"
            read_only  = true
          }
        }
        volume {
          name = "scripts"
          config_map {
            name = "${var.postgres_service_name}-init-scripts"
          }
        }
      }
    }
  }

  wait_for_completion = true
  timeouts {
    create = "5m"
  }

  depends_on = [helm_release.postgresql]
}

data "kubernetes_service_v1" "postgresql" {
  metadata {
    name      = var.postgres_service_name
    namespace = var.postgres_namespace
  }

  depends_on = [helm_release.postgresql]
}

locals {
  service_name = data.kubernetes_service_v1.postgresql.metadata[0].name
  cluster_ip   = data.kubernetes_service_v1.postgresql.spec[0].cluster_ip
  host         = "${local.service_name}.${var.postgres_namespace}.svc.cluster.local"
  service_port = data.kubernetes_service_v1.postgresql.spec[0].port[0].port
  password     = local.cred_password
}

output "postgres_password" {
  value     = local.password
  sensitive = true
}

# One map for the OpenBao credential store (entry 'postgres', or nested under
# the service that embeds this module, e.g. windmill).
output "credentials" {
  description = "All generated PostgreSQL credentials"
  sensitive   = true
  value = {
    password = random_password.postgres_password.result
    user     = var.postgres_user
    database = var.postgres_db
  }
}

output "postgres_db" {
  value = var.postgres_db
}

output "postgres_user" {
  value = var.postgres_user
}

output "postgres_service_name" {
  description = "Name of the Kubernetes Service exposing PostgreSQL"
  value       = local.service_name
}

output "postgres_service_cluster_ip" {
  description = "ClusterIP of the PostgreSQL service"
  value       = local.cluster_ip
}

output "host" {
  value = local.host
}

output "postgres_service_port" {
  description = "First service port for PostgreSQL"
  value       = local.service_port
}

output "connection_string" {
  value = "postgresql://${var.postgres_user}:${local.password}@${local.service_name}.${var.postgres_namespace}.svc.cluster.local:${local.service_port}/${var.postgres_db}?sslmode=disable"
}


# Store wins: OpenBao is authoritative once the entry exists; the legacy
# generator below is only the seed for a fresh environment.
locals {
  cred_password = try(var.credentials["password"], random_password.postgres_password.result)
}

variable "credentials" {
  description = "Values read from OpenBao by the root module. Empty on a fresh environment: the local generators seed the store instead."
  type        = map(string)
  sensitive   = true
  default     = {}
}
