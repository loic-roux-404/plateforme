# Shared LiteLLM gateway (CI + operator LLM traffic). The image is nix-built
# from the same gateway as the macOS LaunchAgent (nixpkgs/litellm-gateway.nix)
# and carries the full model catalog; only the provider keys and the master
# key enter at runtime via the secret below. No database: master-key-only
# mode, no virtual keys, no spend tracking.

resource "kubernetes_namespace_v1" "litellm" {
  metadata {
    name = "litellm"
  }
}

resource "random_password" "master_key" {
  length  = 48
  special = false
}

resource "kubernetes_secret_v1" "litellm" {
  metadata {
    name      = "litellm-env"
    namespace = kubernetes_namespace_v1.litellm.metadata[0].name
  }

  data = {
    OPENCODE_API_KEY      = var.opencode_api_key
    ZAI_API_KEY           = var.zai_api_key
    ALIBABA_TOKEN_API_KEY = var.alibaba_token_api_key
    LITELLM_MASTER_KEY    = local.cred_master_key
  }

  lifecycle {
    precondition {
      condition     = var.opencode_api_key != "" && var.zai_api_key != "" && var.alibaba_token_api_key != ""
      error_message = "litellm needs opencode_api_key, zai_api_key and alibaba_token_api_key: add them as top-level keys to the SOPS env YAML (same names as darwin.yaml)."
    }
  }
}

resource "kubernetes_secret_v1" "registry" {
  count = var.registry_password != "" ? 1 : 0

  metadata {
    name      = "litellm-ghcr"
    namespace = kubernetes_namespace_v1.litellm.metadata[0].name
  }

  type = "kubernetes.io/dockerconfigjson"
  data = {
    ".dockerconfigjson" = jsonencode({
      auths = {
        "ghcr.io" = {
          username = var.registry_username
          password = var.registry_password
          auth     = base64encode("${var.registry_username}:${var.registry_password}")
        }
      }
    })
  }
}

resource "kubernetes_deployment_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.litellm.metadata[0].name
    labels    = { app = "litellm" }
  }

  spec {
    replicas = 1

    # single node: a RollingUpdate surge pod doubles the gateway RAM
    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = { app = "litellm" }
    }

    template {
      metadata {
        labels = { app = "litellm" }
        # roll the pod when provider keys or the master key rotate
        annotations = {
          "checksum/env" = sha256(jsonencode(kubernetes_secret_v1.litellm.data))
        }
      }

      spec {
        dynamic "image_pull_secrets" {
          for_each = kubernetes_secret_v1.registry[*].metadata[0].name
          content {
            name = image_pull_secrets.value
          }
        }

        container {
          name              = "litellm"
          image             = var.image
          image_pull_policy = "Always" # latest tag: pull on every pod start

          port {
            container_port = 4000
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.litellm.metadata[0].name
            }
          }

          # the prometheus callback (litellm_settings in nixpkgs/litellm-gateway.nix)
          # serves metrics from a dedicated process on this port
          env {
            name  = "PROMETHEUS_METRICS_PORT"
            value = "4001"
          }

          resources {
            requests = {
              cpu    = "100m"
              memory = "256Mi"
            }
            limits = {
              memory = "1Gi"
            }
          }

          # unauthenticated process-up check (no upstream calls)
          readiness_probe {
            http_get {
              path = "/health/liveliness"
              port = 4000
            }
            initial_delay_seconds = 10
            period_seconds        = 10
          }

          liveness_probe {
            http_get {
              path = "/health/liveliness"
              port = 4000
            }
            initial_delay_seconds = 30
            period_seconds        = 30
            failure_threshold     = 5
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.litellm.metadata[0].name
    # monitoring-stack scrape convention: label + port named `metrics`
    labels = { monitoring = "true" }
  }

  spec {
    selector = { app = "litellm" }
    port {
      name        = "http"
      port        = 4000
      target_port = 4000
    }
    port {
      name        = "metrics"
      port        = 4001
      target_port = 4001
    }
  }
}

output "litellm_master_key" {
  description = "Master key for every gateway route (Authorization: Bearer / x-api-key). Retrieve: make terragrunt/apps/contabo 1='output -json litellm_master_key'"
  value       = local.cred_master_key
  sensitive   = true
}

output "litellm_url" {
  description = "OpenAI- and Anthropic-compatible base URL on the mesh (CI: ANTHROPIC_BASE_URL / OPENAI_BASE_URL; runners join NetBird first)"
  value       = "https://${var.mesh_host}"
}

# One map for the OpenBao credential store (entry 'litellm').
output "credentials" {
  description = "All generated LiteLLM credentials"
  sensitive   = true
  value = {
    master_key = "sk-${random_password.master_key.result}"
    url        = "https://${var.mesh_host}"
  }
}

# Store wins: OpenBao is authoritative once the entry exists; the legacy
# generator below is only the seed for a fresh environment.
locals {
  cred_master_key = try(var.credentials["master_key"], "sk-${random_password.master_key.result}")
}

variable "credentials" {
  description = "Values read from OpenBao by the root module. Empty on a fresh environment: the local generators seed the store instead."
  type        = map(string)
  sensitive   = true
  default     = {}
}
