resource "kubernetes_namespace_v1" "windmill" {
  metadata {
    name = "windmill"
  }
}

# Windmill's early migrations create windmill_admin WITH BYPASSRLS inside
# error-swallowing DO blocks: the non-superuser connection user cannot create
# them, and the first bare GRANT migration then fails ("role windmill_admin
# does not exist"). Pre-create the roles as the postgres superuser on first
# init — upstream init-db-as-superuser.sql, made idempotent.
locals {
  windmill_initdb_sql = <<-SQL
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'windmill_user') THEN
        CREATE ROLE windmill_user;
      END IF;
      IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'windmill_admin') THEN
        CREATE ROLE windmill_admin WITH BYPASSRLS;
      END IF;
    END
    $$;
    GRANT windmill_user TO windmill_admin;
    GRANT windmill_admin TO windmill;
    GRANT windmill_user TO windmill;
    GRANT USAGE ON SCHEMA public TO windmill_user, windmill_admin;
    GRANT ALL ON ALL TABLES IN SCHEMA public TO windmill_user;
    GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO windmill_user;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO windmill_user;
    ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO windmill_user;
    -- pgvector (bundled in the bitnami image); scripts run against the
    -- windmill database as the postgres superuser, so no \connect needed.
    CREATE EXTENSION IF NOT EXISTS vector;
  SQL
}

# Windmill needs only PostgreSQL — no MongoDB, no Valkey.
module "windmill_postgres" {
  source = "../postgres"

  postgres_db               = "windmill"
  postgres_user             = "windmill"
  postgres_service_name     = "windmill-postgres"
  postgres_namespace        = kubernetes_namespace_v1.windmill.metadata[0].name
  postgres_persistence_size = var.postgres_persistence_size
  postgres_storage_class    = var.storage_class
  postgres_initdb_scripts   = { "windmill-roles.sql" = local.windmill_initdb_sql }
}

resource "helm_release" "windmill" {
  name             = "windmill"
  namespace        = kubernetes_namespace_v1.windmill.metadata[0].name
  repository       = "https://windmill-labs.github.io/windmill-helm-charts"
  chart            = "windmill"
  version          = var.chart_version
  create_namespace = false

  timeout       = 600
  wait_for_jobs = true
  atomic        = true

  values = [
    yamlencode({

      postgresql = { enabled = false }
      minio      = { enabled = false }

      windmill = {
        # databaseSecret wraps the URL in the windmill-database Secret so it
        # never appears as a plain env value in the pod spec
        databaseUrl    = module.windmill_postgres.connection_string
        databaseSecret = true

        # no ingress: the NetBird reverse proxy (paas layer) serves the mesh
        # host, so pin BASE_URL to it (cookies, redirects, worker callbacks)
        baseDomain   = var.mesh_host
        baseProtocol = "https"

        appReplicas = 1
        # windmill-extra = unified LSP / multiplayer / debugger pod
        extraReplicas = var.enable_extra ? 1 : 0

        app = {
          resources = var.app_resources
        }

        # list override replaces the chart defaults (default 3 / native 1 /
        # gpu 0); native stays at 1 so nativets jobs are not queued forever
        workerGroups = [
          {
            name     = "default"
            replicas = 1
            # chart default is 604800 (7 days): a local destroy would wait
            # that long for running jobs
            terminationGracePeriodSeconds = 60
            resources                     = var.worker_resources
          },
          {
            name     = "native"
            replicas = 1
            resources = {
              limits = { memory = "256Mi" }
            }
          }
        ]
      }

      # Admin UI only: exposed by the NetBird reverse proxy (paas layer),
      # which dials the windmill-app Service directly. No ingress, no mesh cert.
      ingress = {
        enabled = false
      }

    })
  ]
}

output "namespace" {
  value = kubernetes_namespace_v1.windmill.metadata[0].name
}

# the chart hardcodes the Service name (templates/app.yaml), port 8000
output "service_name" {
  value = "windmill-app"
}

output "service_port" {
  value = 8000
}
