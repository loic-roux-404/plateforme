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
    LITELLM_MASTER_KEY    = "sk-${random_password.master_key.result}"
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
  }

  spec {
    selector = { app = "litellm" }
    port {
      port        = 4000
      target_port = 4000
    }
  }
}

resource "kubernetes_ingress_v1" "litellm" {
  metadata {
    name      = "litellm"
    namespace = kubernetes_namespace_v1.litellm.metadata[0].name
    annotations = {
      "cert-manager.io/cluster-issuer"                 = var.cert_manager_cluster_issuer
      "nginx.ingress.kubernetes.io/proxy-body-size"    = "10m"
      # LLM responses stream for minutes
      "nginx.ingress.kubernetes.io/proxy-read-timeout" = "3600"
      "nginx.ingress.kubernetes.io/proxy-send-timeout" = "3600"
      "nginx.ingress.kubernetes.io/ssl-redirect"       = "true"
    }
  }

  spec {
    ingress_class_name = var.k8s_ingress_class

    tls {
      hosts       = [var.litellm_hostname]
      secret_name = "${var.litellm_hostname}-tls"
    }

    rule {
      host = var.litellm_hostname
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service_v1.litellm.metadata[0].name
              port {
                number = 4000
              }
            }
          }
        }
      }
    }
  }
}

output "litellm_master_key" {
  description = "Master key for every gateway route (Authorization: Bearer / x-api-key). Retrieve: make terragrunt/apps/contabo 1='output -json litellm_master_key'"
  value       = "sk-${random_password.master_key.result}"
  sensitive   = true
}

output "litellm_url" {
  description = "OpenAI- and Anthropic-compatible base URL (CI: ANTHROPIC_BASE_URL / OPENAI_BASE_URL)"
  value       = "https://${var.litellm_hostname}"
}