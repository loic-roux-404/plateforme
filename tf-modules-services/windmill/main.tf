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

resource "kubernetes_secret_v1" "superadmin" {
  metadata {
    name      = "windmill-superadmin"
    namespace = kubernetes_namespace_v1.windmill.metadata[0].name
  }

  data = {
    SUPERADMIN_SECRET = var.superadmin_secret
  }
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

        # no admin ingress: the NetBird reverse proxy (paas layer) serves the
        # mesh host, so pin BASE_URL to it (cookies, redirects, worker callbacks)
        baseDomain   = var.mesh_host
        baseProtocol = "https"

        appReplicas = 1
        # windmill-extra = unified LSP / multiplayer / debugger pod
        extraReplicas = var.enable_extra ? 1 : 0

        app = {
          resources = var.app_resources
          # server-only: any Bearer equal to SUPERADMIN_SECRET authenticates as
          # a full superadmin, so the restful provider (same value, generated
          # in tf-root-apps) works on the first apply, before any UI login
          extraEnv = [{
            name = "SUPERADMIN_SECRET"
            valueFrom = {
              secretKeyRef = {
                name = kubernetes_secret_v1.superadmin.metadata[0].name
                key  = "SUPERADMIN_SECRET"
              }
            }
          }]
        }

        # chart defaults keep requireSignedDebugRequests and
        # requireSignedMultiplayerRequests true; pin the debugger Origin to the
        # mesh UI so the public websocket ingress rejects cross-site handshakes
        windmillExtra = {
          debugAllowedOrigins = "https://${var.mesh_host}"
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
      # which dials the windmill-app Service directly. No admin ingress.
      # The chart ingress would also publish "/" on baseDomain (the mesh host),
      # so the websocket paths get their own ingress below instead.
      ingress = {
        enabled = false
      }

    })
  ]
}

# Public websocket route. The reverse proxy dials windmill-app:8000 only, so
# /ws/* (LSP) and /ws_debug/* (debugger) never reach windmill-extra:3000 through
# the mesh: the app answers the upgrade with its SPA HTML and the browser
# handshake fails. The UI points its websocket base here through the
# ws_base_url instance setting below. No NetBird gate on purpose: the extra
# gateway still requires windmill-signed tokens on every route except ping /
# health, and nginx rate-limits per client IP. /ws_mp/* stays off: multiplayer
# is Enterprise Edition (enterprise.enabled).
resource "kubernetes_ingress_v1" "ws" {
  count = var.enable_extra && var.ws_public_host != "" ? 1 : 0

  metadata {
    name      = "windmill-ws"
    namespace = kubernetes_namespace_v1.windmill.metadata[0].name
    annotations = {
      "cert-manager.io/cluster-issuer"                 = var.cert_manager_cluster_issuer
      "nginx.ingress.kubernetes.io/limit-rps"          = "5"
      "nginx.ingress.kubernetes.io/limit-connections"  = "10"
      "nginx.ingress.kubernetes.io/proxy-read-timeout" = "3600"
      "nginx.ingress.kubernetes.io/proxy-send-timeout" = "3600"
    }
  }

  spec {
    ingress_class_name = var.k8s_ingress_class

    tls {
      hosts       = [var.ws_public_host]
      secret_name = "${var.ws_public_host}-tls"
    }

    rule {
      host = var.ws_public_host
      http {
        dynamic "path" {
          for_each = ["/ws/", "/ws_debug/"]
          content {
            path      = path.value
            path_type = "Prefix"
            backend {
              service {
                name = "windmill-extra"
                port {
                  number = 3000
                }
              }
            }
          }
        }
      }
    }
  }
}

# Instance-level configuration through the windmill API (restful provider in
# tf-root-apps: https://<mesh_host>, Bearer = the generated SUPERADMIN_SECRET
# the server pod also gets). Both restful resources depend on the helm release
# so the API is up before the first call. Operator prerequisite: the secret
# variable u/admin/freed_customai (the OpenCode Zen key) must exist in the
# admins workspace — a missing variable fails at AI request time, not at
# apply time.
locals {
  # Zen ids verified for chat-completions in this repo (nixos-darwin/litellm.nix
  # zenModels); token windows from nixos-darwin/vscode-agent.nix.
  zen_default_model = "kimi-k3.1-pro"
  zen_fast_model    = "deepseek-v4.1-flash"

  # Zen rejects header-less requests with 400 MissingSessionID. Same static
  # routing hint as litellm.nix zenSessionId — affinity, not auth.
  zen_session_id = "5f3e1c2a-7b8d-4e6f-9a0b-1c2d3e4f5a6b"

  instance_settings = merge(
    var.enable_extra && var.ws_public_host != "" ? {
      # the editor's sockets leave the mesh for the public websocket ingress
      ws_base_url = "wss://${var.ws_public_host}"
    } : {},
    {
      ai_config = {
        providers = {
          customai = {
            resource_path = "u/admin/opencode_zen"
            models        = [local.zen_default_model, local.zen_fast_model]
          }
        }
        default_model         = { provider = "customai", model = local.zen_default_model }
        metadata_model        = { provider = "customai", model = local.zen_fast_model }
        code_completion_model = { provider = "customai", model = local.zen_fast_model }
        custom_prompts        = {}
        max_tokens_per_model = {
          "customai:${local.zen_default_model}" = 32768
          "customai:${local.zen_fast_model}"    = 16384
        }
        context_window_per_model = {
          "customai:${local.zen_default_model}" = 1048576
          "customai:${local.zen_fast_model}"    = 1048576
        }
        model_pricing              = {}
        custom_ai_reasoning_levels = {}
        copilot_disabled           = false
        sessions_storage_disabled  = false
        sessions_retention_days    = 30
      }
      ai_sessions_instance_storage_fallback = true
    }
  )
}

# customai resource in admins. The key stays a $var reference, never inline.
# windmill's resource create/update endpoints answer with plain text
# ("resource <path> created"), which the restful provider cannot parse — a
# local probe showed only empty response bodies pass, and v0.26.0 is the
# latest provider. So the resource goes through a hash-named create-or-update
# Job (same pattern as the postgres initdb replay); the settings below, whose
# POST answers empty, stay restful.
locals {
  customai_body = {
    path          = "u/admin/opencode_zen"
    resource_type = "customai"
    description   = "OpenCode Zen (OpenAI-compatible)"
    is_oauth      = false
    value = {
      base_url          = "https://opencode.ai/zen/go/v1"
      api_key           = "$var:u/admin/freed_customai"
      headers           = { "x-opencode-session" = local.zen_session_id }
      request_overrides = {}
    }
  }
}

resource "kubernetes_job_v1" "customai" {
  metadata {
    name      = "windmill-customai-${substr(sha256(jsonencode(local.customai_body)), 0, 8)}"
    namespace = kubernetes_namespace_v1.windmill.metadata[0].name
  }

  spec {
    backoff_limit = 2
    template {
      metadata {}
      spec {
        restart_policy = "Never"
        container {
          name              = "curl"
          image             = "curlimages/curl:8.11.1"
          image_pull_policy = "IfNotPresent"
          command = ["/bin/sh", "-ec", <<-SH
            BASE=http://windmill-app.windmill.svc.cluster.local:8000
            AUTH="Authorization: Bearer $SUPERADMIN_SECRET"
            CT="Content-Type: application/json"
            BODY='${jsonencode(local.customai_body)}'
            code=$(curl -s -o /tmp/out -w '%%{http_code}' -X POST "$BASE/api/w/admins/resources/create" -H "$AUTH" -H "$CT" -d "$BODY")
            if [ "$code" != "201" ]; then
              echo "create returned $code: $(cat /tmp/out); updating instead"
              curl -sf -X POST "$BASE/api/w/admins/resources/update/u/admin/opencode_zen" -H "$AUTH" -H "$CT" -d "$BODY"
            fi
          SH
          ]

          env {
            name = "SUPERADMIN_SECRET"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.superadmin.metadata[0].name
                key  = "SUPERADMIN_SECRET"
              }
            }
          }
        }
      }
    }
  }

  wait_for_completion = true
  timeouts {
    create = "5m"
  }

  depends_on = [helm_release.windmill]
}

# Global settings: POST {value=...} per key. restful_operation, not
# restful_resource: the GET returns the bare value rather than the {value=...}
# envelope, which would diff forever. A body change re-POSTs. No delete call:
# the settings live in the windmill DB this module's namespace destroy removes.
resource "restful_operation" "instance_setting" {
  # for_each over the KEYS: the settings map mixes value types (string,
  # object, bool), which is neither a map nor a set of strings for for_each
  for_each = toset(keys(local.instance_settings))

  path   = "/api/settings/global/${each.key}"
  method = "POST"
  body   = { value = local.instance_settings[each.key] }

  depends_on = [helm_release.windmill, kubernetes_job_v1.customai]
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
