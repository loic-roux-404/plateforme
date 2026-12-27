# OpenBao server for the credential view (paas layer). This module only runs
# the server and mints its bootstrap credentials; the contents (KV mount,
# read policy, OIDC login, one entry per service) are the apps layer's
# tf-modules-services/openbao-config module, which logs in with the userpass
# admin created below.
#
# Trust model (deliberate): the static unseal key and the admin password live
# in a Kubernetes Secret and in Terraform state — whoever can read either can
# unseal or administer the store. OpenBao advises a separate source of trust
# for the seal (https://openbao.org/docs/configuration/seal/static/); this
# platform already keeps every other credential in the same two places. The
# operator-facing login is OIDC through Dex and read-only.

resource "kubernetes_namespace_v1" "openbao" {
  metadata {
    name = var.namespace
  }
}

# The static seal wants a 32-byte AES-256-GCM-96 key, base64 or hex encoded
# when it comes from env://.
resource "random_bytes" "unseal_key" {
  length = 32
}

# Break-glass login (userpass, root policy) and the credential the apps layer
# authenticates with. Self-init runs on an empty volume only: rotating this
# password afterwards means changing it through the API, not in Terraform.
resource "random_password" "admin" {
  length  = 32
  special = false
}

resource "kubernetes_secret_v1" "bootstrap" {
  metadata {
    name      = "openbao-bootstrap"
    namespace = kubernetes_namespace_v1.openbao.metadata[0].name
  }

  data = {
    OPENBAO_UNSEAL_KEY     = random_bytes.unseal_key.base64
    OPENBAO_ADMIN_PASSWORD = random_password.admin.result
  }
}

locals {
  # The chart renders server.standalone.config into a ConfigMap, so no secret
  # value may appear in it: the seal key and the admin password are read from
  # the environment (extraSecretEnvironmentVars below). tls is disabled on the
  # listener because the NetBird reverse proxy terminates TLS and dials this
  # Service directly; api_addr is the mesh URL the browser and Dex see.
  server_config = <<-EOT
    ui            = true
    disable_mlock = true
    api_addr      = "https://${var.mesh_host}"
    cluster_addr  = "http://127.0.0.1:8201"

    listener "tcp" {
      address     = "0.0.0.0:8200"
      tls_disable = 1
    }

    storage "file" {
      path = "/openbao/data"
    }

    seal "static" {
      current_key_id = "tf-${substr(sha256(random_bytes.unseal_key.base64), 0, 12)}"
      current_key    = "env://OPENBAO_UNSEAL_KEY"
    }

    initialize "bootstrap" {
      request "userpass-auth" {
        operation = "create"
        path      = "sys/auth/userpass"
        data = {
          type = "userpass"
        }
      }

      request "admin-user" {
        operation = "update"
        path      = "auth/userpass/users/admin"
        data = {
          password = {
            eval_type       = "string"
            eval_source     = "env"
            env_var         = "OPENBAO_ADMIN_PASSWORD"
            require_present = true
          }
          token_policies = ["root"]
        }
      }
    }
  EOT
}

resource "helm_release" "openbao" {
  name             = "openbao"
  namespace        = kubernetes_namespace_v1.openbao.metadata[0].name
  repository       = "https://openbao.github.io/openbao-helm"
  chart            = "openbao"
  version          = var.chart_version
  create_namespace = false

  timeout        = 600
  wait_for_jobs  = true
  atomic         = true
  take_ownership = true

  values = [
    yamlencode({
      # no agent injector, no CSI provider: nothing consumes secrets as files
      injector = { enabled = false }
      csi      = { enabled = false }
      ui       = { enabled = true, serviceType = "ClusterIP" }

      server = {
        # apiAddr/clusterAddr are read by the statefulset in EVERY mode, not
        # just HA: they become BAO_API_ADDR / BAO_CLUSTER_ADDR, and env beats
        # the config file. Left unset, the chart advertises the pod IP, which
        # no browser on the mesh can reach and which breaks the OIDC redirect.
        ha = {
          enabled     = false
          apiAddr     = "https://${var.mesh_host}"
          clusterAddr = "http://127.0.0.1:8201"
        }
        standalone = { enabled = true, config = local.server_config }

        dataStorage = {
          enabled      = true
          size         = var.storage_size
          storageClass = var.storage_class
          mountPath    = "/openbao/data"
        }
        auditStorage = { enabled = false }

        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { memory = "256Mi" }
        }

        # OIDC (Dex) and userpass only: no Kubernetes auth method, so the
        # server ServiceAccount needs no token-review ClusterRoleBinding.
        authDelegator = { enabled = false }

        extraSecretEnvironmentVars = [
          {
            envName    = "OPENBAO_UNSEAL_KEY"
            secretName = kubernetes_secret_v1.bootstrap.metadata[0].name
            secretKey  = "OPENBAO_UNSEAL_KEY"
          },
          {
            envName    = "OPENBAO_ADMIN_PASSWORD"
            secretName = kubernetes_secret_v1.bootstrap.metadata[0].name
            secretKey  = "OPENBAO_ADMIN_PASSWORD"
          },
        ]
      }
    })
  ]
}
