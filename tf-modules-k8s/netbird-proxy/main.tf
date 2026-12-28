# BYOP reverse proxy (embedded mode): joins the mesh as its own peer and
# gives the account cluster the Private capability. Admin services are
# NetBird-Only (private=true, access groups ops/ci) and target this cluster
# with direct_upstream: the pod dials ClusterIP Services over cluster DNS,
# no ingress controller and no operator NetworkResource in the path.
# TLS: one multi-SAN cert from cert-manager in static mode (no public
# inbound; the built-in ACME cannot validate private domains).
resource "kubernetes_namespace_v1" "netbird" {
  metadata {
    name = var.namespace
  }
}

resource "kubernetes_secret_v1" "proxy_token" {
  metadata {
    name      = "netbird-proxy-token"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
  }

  data = {
    NB_PROXY_TOKEN = var.proxy_token
  }
}

# http-01 via the existing ClusterIssuer: cert-manager creates a transient
# solver Ingress on the public class per SAN, so the challenge validates
# even though the admin hosts themselves have no public Ingress.
resource "kubernetes_manifest" "proxy_certificate" {
  manifest = {
    apiVersion = "cert-manager.io/v1"
    kind       = "Certificate"
    metadata = {
      name      = "netbird-proxy-tls"
      namespace = kubernetes_namespace_v1.netbird.metadata[0].name
    }
    spec = {
      secretName = "netbird-proxy-tls"
      dnsNames   = var.certificate_dns_names
      issuerRef = {
        kind = "ClusterIssuer"
        name = var.issuer_name
      }
    }
  }

  # The paas layer talks to OpenBao over this certificate's mesh host, so the
  # apply must not continue before it is issued.
  wait {
    condition {
      type   = "Ready"
      status = "True"
    }
  }

  timeouts {
    create = "10m"
    update = "10m"
  }
}

# shortcut: the embedded peer identity is in-memory only (the proxy
# generates a fresh WireGuard keypair + proxy UUID per process; no
# state-path flag exists upstream as of 0.82). Every restart registers new
# proxy peers — upgrade when the proxy supports identity persistence.
# The emptyDir just keeps the geolocation default dir writable.

resource "kubernetes_deployment_v1" "proxy" {
  metadata {
    name      = "netbird-proxy"
    namespace = kubernetes_namespace_v1.netbird.metadata[0].name
  }

  spec {
    replicas = 1
    # one proxy identity per process: never run two at once
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = {
        app = "netbird-proxy"
      }
    }
    template {
      metadata {
        labels = {
          app = "netbird-proxy"
        }
      }
      spec {
        container {
          name  = "proxy"
          image = var.image

          env {
            name = "NB_PROXY_TOKEN"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.proxy_token.metadata[0].name
                key  = "NB_PROXY_TOKEN"
              }
            }
          }
          env {
            name  = "NB_PROXY_DOMAIN"
            value = var.domain
          }
          env {
            name  = "NB_PROXY_MANAGEMENT_ADDRESS"
            value = var.management_address
          }
          env {
            name  = "NB_PROXY_PRIVATE"
            value = "true"
          }
          # ordinary listener stays on pod loopback; private overlay
          # listeners use 80/443 on the WireGuard interface independently
          env {
            name  = "NB_PROXY_ADDRESS"
            value = "127.0.0.1:8443"
          }
          env {
            name  = "NB_PROXY_ACME_CERTIFICATES"
            value = "false"
          }
          env {
            name  = "NB_PROXY_CERTIFICATE_DIRECTORY"
            value = "/certs"
          }
          env {
            name  = "NB_PROXY_REQUIRE_SUBDOMAIN"
            value = "true"
          }
          # default binds localhost only; kubelet probes hit the pod IP
          env {
            name  = "NB_PROXY_HEALTH_ADDRESS"
            value = "0.0.0.0:8080"
          }

          port {
            name           = "health"
            container_port = 8080
          }

          readiness_probe {
            tcp_socket {
              port = 8080
            }
            initial_delay_seconds = 5
            period_seconds        = 10
          }
          liveness_probe {
            tcp_socket {
              port = 8080
            }
            initial_delay_seconds = 30
            period_seconds        = 20
          }

          resources {
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
            limits = {
              memory = "512Mi"
            }
          }

          volume_mount {
            name       = "state"
            mount_path = "/var/lib/netbird"
          }
          volume_mount {
            name       = "certs"
            mount_path = "/certs"
            read_only  = true
          }
        }

        volume {
          name = "state"
          empty_dir {}
        }
        # static mode reads tls.crt/tls.key — the cert-manager secret keys
        # match; projected updates hot-reload on rotation
        volume {
          name = "certs"
          secret {
            secret_name = "netbird-proxy-tls"
          }
        }
      }
    }
  }
}
