resource "kubernetes_namespace_v1" "n8n" {
  metadata {
    name = "n8n"
  }
}

module "valkey" {
  source = "../valkey"

  valkey_namespace           = kubernetes_namespace_v1.n8n.metadata[0].name
  valkey_helm_repo           = "https://valkey.io/valkey-helm"
  replica_count              = 1
  data_storage_enabled       = true
  data_storage_requestedSize = var.valkey_persistence_size
  data_storage_className     = var.storage_class
  data_storage_keepPvc       = false
}

module "n8n_postgres" {
  source                    = "../postgres"
  postgres_db               = "n8n"
  postgres_user             = "n8n"
  postgres_service_name     = "n8n-postgres"
  postgres_namespace        = kubernetes_namespace_v1.n8n.metadata[0].name
  postgres_persistence_size = var.postgres_persistence_size
  postgres_storage_class    = var.storage_class
}

resource "random_password" "n8n_encryption_key" {
  length  = 32
  special = false
  upper   = true
  lower   = true
  numeric = true
}

locals {
  n8n_helm_values = {
    db = {
      type = "postgresdb"
    }

    externalPostgresql = {
      host     = module.n8n_postgres.postgres_service_name
      port     = 5432
      database = module.n8n_postgres.postgres_db
      username = module.n8n_postgres.postgres_user
      password = module.n8n_postgres.postgres_password
    }

    encryptionKey = local.cred_encryption_key

    # the chart templates NODE_OPTIONS for every pod from this list; the
    # default 300MB heap OOM-kills n8n 2.x at startup ("Ineffective
    # mark-compacts near heap limit")
    taskRunners = {
      external = {
        nodeOptions = ["--max-old-space-size=1024"]
      }
    }

    main = {
      count = 1

      # the chart's own default is empty; it then derives N8N_EDITOR_BASE_URL
      # from the first ingress host (the public one), so pin it to the mesh host
      editorBaseUrl = "https://${var.mesh_host}/"
      extraEnvVars = {
        N8N_WEBHOOK_URL = "https://${var.n8n_hostname}/"
        N8N_PROXY_HOPS  = "1"
        # Prometheus /metrics on 5678, scraped by the monitoring stack
        N8N_METRICS                       = "true"
        N8N_METRICS_INCLUDE_QUEUE_METRICS = "true"
      }

      persistence = {
        enabled      = true
        accessMode   = "ReadWriteOnce"
        size         = var.n8n_persistence_size
        storageClass = var.storage_class
      }
      resources = var.n8n_resources

      # cold start (image pull + db migrations) can exceed the chart's tight
      # probe defaults on a small shared node — liveness then kill-loops the
      # pod before n8n ever listens on 5678
      livenessProbe = {
        initialDelaySeconds = 240
        periodSeconds       = 30
        failureThreshold    = 10
      }
      readinessProbe = {
        initialDelaySeconds = 60
        periodSeconds       = 15
        failureThreshold    = 20
      }
    }

    worker = {
      mode = "queue"

      extraEnvVars = {
        N8N_WEBHOOK_URL = "https://${var.n8n_hostname}/"
        N8N_PROXY_HOPS  = "1"
      }

      livenessProbe = {
        initialDelaySeconds = 240
        periodSeconds       = 30
        failureThreshold    = 10
      }
      readinessProbe = {
        initialDelaySeconds = 60
        periodSeconds       = 15
        failureThreshold    = 20
      }
    }

    externalRedis = {
      host = "${module.valkey.valkey_service_name}.${kubernetes_namespace_v1.n8n.metadata[0].name}.svc.cluster.local"
      port = module.valkey.valkey_service_port
    }

    ingress = {
      enabled   = true
      className = var.k8s_ingress_class
      # the public host keeps only the public paths; the editor lives on the
      # mesh host, served by the NetBird reverse proxy (paas layer)
      annotations = {
        "kubernetes.io/ingress.class"                 = var.k8s_ingress_class
        "cert-manager.io/cluster-issuer"              = var.cert_manager_cluster_issuer
        "nginx.ingress.kubernetes.io/proxy-body-size" = "50m"
        "nginx.ingress.kubernetes.io/ssl-redirect"    = "true"
      }
      hosts = [
        {
          host = var.n8n_hostname
          paths = [
            for p in var.public_paths : {
              path     = p
              pathType = "Prefix"
            }
          ]
        }
      ]
      tls = [
        {
          hosts      = [var.n8n_hostname]
          secretName = "${var.n8n_hostname}-tls"
        }
      ]
    }
  }
}

resource "helm_release" "n8n" {
  name             = "n8n"
  repository       = "https://community-charts.github.io/helm-charts"
  chart            = "n8n"
  version          = var.n8n_version
  namespace        = kubernetes_namespace_v1.n8n.metadata[0].name
  create_namespace = false

  timeout       = 300
  wait_for_jobs = true
  atomic        = true

  values = [yamlencode(local.n8n_helm_values)]
}

output "n8n_encryption_key" {
  description = "The generated encryption key for n8n (save this securely!)"
  value       = local.cred_encryption_key
  sensitive   = true
}

# One map for the OpenBao credential store (entry 'n8n').
output "credentials" {
  description = "All generated n8n credentials"
  sensitive   = true
  value = {
    encryption_key = random_password.n8n_encryption_key.result
  }
}

output "n8n_postgres_db" {
  description = "postgres db for n8n"
  value       = module.n8n_postgres.postgres_db
  sensitive   = true
}

output "n8n_postgres_user" {
  description = "postgres user for n8n"
  value       = module.n8n_postgres.postgres_user
  sensitive   = true
}

output "n8n_postgres_password" {
  description = "password for postgres user n8n"
  value       = module.n8n_postgres.postgres_password
  sensitive   = true
}


# Store wins: OpenBao is authoritative once the entry exists; the legacy
# generator below is only the seed for a fresh environment.
locals {
  cred_encryption_key = try(var.credentials["encryption_key"], random_password.n8n_encryption_key.result)
}

variable "credentials" {
  description = "Values read from OpenBao by the root module. Empty on a fresh environment: the local generators seed the store instead."
  type        = map(string)
  sensitive   = true
  default     = {}
}
