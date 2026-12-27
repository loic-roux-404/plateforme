locals {
  labels     = { app = "playwright-mcp" }
  dns_name   = "playwright-mcp.${var.namespace}.svc.cluster.local"
  mcp_port   = 8931
  image_name = "mcr.microsoft.com/playwright/mcp:latest@sha256:e2b408bd18452f9fcdbdda0d00c8377c430aaa6525cdc647e06557e4ec240fd3"
}

resource "kubernetes_deployment_v1" "playwright_mcp" {
  metadata {
    name      = "playwright-mcp"
    namespace = var.namespace
    labels    = local.labels
  }

  spec {
    replicas = 1

    # Chromium uses up to 2 GiB; do not double that with a rolling-update surge.
    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = local.labels
    }

    template {
      metadata {
        labels = local.labels
      }

      spec {
        automount_service_account_token = false

        container {
          name              = "playwright-mcp"
          image             = local.image_name
          image_pull_policy = "Always"

          # Keep tini as PID 1 to reap browser processes. The image entrypoint
          # supplies the same Chromium, headless and no-sandbox flags.
          command = ["/usr/bin/tini", "-s", "--", "node", "/app/cli.js"]
          args = [
            "--headless",
            "--browser", "chromium",
            "--no-sandbox",
            "--port", tostring(local.mcp_port),
            "--host", "0.0.0.0",
            # 127.0.0.1 is the node loopback tunnel address T3 dials; without it
            # the server answers 403 and T3 reports "needs a sign-in".
            "--allowed-hosts", "${local.dns_name}:${local.mcp_port},localhost:${local.mcp_port},127.0.0.1:${local.mcp_port}",
            # Release Chromium memory between calls; the next call relaunches it.
            "--idle-timeout", "60000",
          ]

          port {
            name           = "mcp"
            container_port = local.mcp_port
          }

          resources {
            requests = {
              cpu    = "500m"
              memory = "1Gi"
            }
            limits = {
              cpu    = "2"
              memory = "2Gi"
            }
          }

          volume_mount {
            name       = "dshm"
            mount_path = "/dev/shm"
          }

          readiness_probe {
            tcp_socket {
              port = local.mcp_port
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }

          liveness_probe {
            tcp_socket {
              port = local.mcp_port
            }
            initial_delay_seconds = 15
            period_seconds        = 20
          }
        }

        volume {
          name = "dshm"
          empty_dir {
            medium     = "Memory"
            size_limit = "1Gi"
          }
        }
      }
    }
  }
}

# ClusterIP only: the MCP endpoint has no authentication and must not be
# exposed through public ingress or the NetBird reverse proxy.
resource "kubernetes_service_v1" "playwright_mcp" {
  metadata {
    name      = "playwright-mcp"
    namespace = var.namespace
    labels    = local.labels
  }

  spec {
    selector = local.labels
    port {
      name        = "mcp"
      port        = local.mcp_port
      target_port = "mcp"
    }
  }
}
