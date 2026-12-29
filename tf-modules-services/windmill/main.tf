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

  # store wins for the embedded database too
  credentials = try({ password = var.credentials["postgres_password"] }, {})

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
              # native mode forces NUM_WORKERS=8: 256Mi left no headroom
              limits = { memory = "512Mi" }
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
# the server pod also gets). The settings depend on the helm release so the
# API is up before the first call. AI is wired only when the shared LiteLLM
# gateway is deployed (litellm_base_url non-empty): the gateway owns the
# provider keys, the Zen session header and the cross-provider failovers.
locals {
  ai_enabled = var.litellm_base_url != ""

  # Zen ids the gateway serves verbatim (nixpkgs/litellm-gateway.nix zenModels);
  # token windows measured against Zen (.agents/local-skills/zen-model-onboarding).
  zen_default_model = "kimi-k3.1-pro"
  zen_fast_model    = "deepseek-v4.1-flash"

  # null-filtered instead of a conditional map: the true/false object types
  # of a conditional must match, and {} lacks the ai_config attribute
  instance_settings = { for k, v in merge(
    var.enable_extra && var.ws_public_host != "" ? {
      # the editor's sockets leave the mesh for the public websocket ingress
      ws_base_url = "wss://${var.ws_public_host}"
    } : {},
    {
      ai_config = local.ai_enabled ? {
        providers = {
          customai = {
            resource_path = "u/admin/litellm"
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
      } : null
      ai_sessions_instance_storage_fallback = local.ai_enabled ? true : null
      # password login stays on alongside SSO: a dashboard toggle to true
      # would lock out every password account, so each apply reverts it
      disable_password_login = false
      # SSO through Dex (GitHub connector, org + teams allowlist there). The
      # key is the callback suffix registered on the Dex client:
      # {BASE_URL}/user/login_callback/dex
      oauths = var.oidc_client != null ? {
        dex = {
          id           = var.oidc_client.client_id
          secret       = var.oidc_client.client_secret
          display_name = "GitHub"
          login_config = {
            auth_url     = "${var.oidc_client.issuer}/auth"
            token_url    = "${var.oidc_client.issuer}/token"
            userinfo_url = "${var.oidc_client.issuer}/userinfo"
            scopes       = ["openid", "profile", "email", "groups"]
          }
        }
      } : null
    }
  ) : k => v if v != null }
}

# customai resource in admins, pointing at the in-cluster LiteLLM Service.
# The master key stays a $var reference, never inline: the Job stores it as
# the secret variable u/admin/litellm_master_key first (Terraform-managed).
# windmill's resource/variable create/update endpoints answer with plain text
# ("resource <path> created"), which the restful provider cannot parse — a
# local probe showed only empty response bodies pass, and v0.26.0 is the
# latest provider. So both go through a hash-named create-or-update Job (same
# pattern as the postgres initdb replay); the settings below, whose POST
# answers empty, stay restful.
locals {
  customai_body = {
    path          = "u/admin/litellm"
    resource_type = "customai"
    description   = "LiteLLM gateway (OpenAI-compatible)"
    is_oauth      = false
    value = {
      base_url = var.litellm_base_url
      api_key  = "$var:u/admin/litellm_master_key"
      # the gateway adds the Zen session header itself
      headers           = {}
      request_overrides = {}
    }
  }
}

resource "kubernetes_secret_v1" "litellm_key" {
  count = local.ai_enabled ? 1 : 0

  metadata {
    name      = "windmill-litellm"
    namespace = kubernetes_namespace_v1.windmill.metadata[0].name
  }

  data = {
    LITELLM_API_KEY = var.litellm_api_key
  }

  lifecycle {
    precondition {
      condition     = var.litellm_api_key != ""
      error_message = "litellm_base_url is set but litellm_api_key is empty: wire the gateway master key from tf-root-apps."
    }
  }
}

resource "kubernetes_job_v1" "customai" {
  count = local.ai_enabled ? 1 : 0

  metadata {
    # the key joins the hash so a master-key rotation re-runs the variable update
    name      = "windmill-customai-${substr(sha256("${jsonencode(local.customai_body)}${var.litellm_api_key}"), 0, 8)}"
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
            # retry transient DNS/connect errors (curl exit 6/7) during cluster churn
            curl() { command curl --retry 6 --retry-all-errors --retry-delay 2 --connect-timeout 8 "$@"; }
            BASE=http://windmill-app.windmill.svc.cluster.local:8000
            AUTH="Authorization: Bearer $SUPERADMIN_SECRET"
            CT="Content-Type: application/json"
            # master key is alphanumeric (random_password special=false): JSON-safe
            VAR_BODY='{"path":"u/admin/litellm_master_key","value":"'"$LITELLM_API_KEY"'","is_secret":true,"description":"LiteLLM gateway master key (Terraform-managed)"}'
            code=$(curl -s -o /tmp/out -w '%%{http_code}' -X POST "$BASE/api/w/admins/variables/create" -H "$AUTH" -H "$CT" -d "$VAR_BODY")
            if [ "$code" != "201" ]; then
              echo "variable create returned $code: $(cat /tmp/out); updating instead"
              curl -sf -X POST "$BASE/api/w/admins/variables/update/u/admin/litellm_master_key" -H "$AUTH" -H "$CT" -d "$VAR_BODY"
            fi
            BODY='${jsonencode(local.customai_body)}'
            code=$(curl -s -o /tmp/out -w '%%{http_code}' -X POST "$BASE/api/w/admins/resources/create" -H "$AUTH" -H "$CT" -d "$BODY")
            if [ "$code" != "201" ]; then
              echo "create returned $code: $(cat /tmp/out); updating instead"
              curl -sf -X POST "$BASE/api/w/admins/resources/update/u/admin/litellm" -H "$AUTH" -H "$CT" -d "$BODY"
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

          env {
            name = "LITELLM_API_KEY"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.litellm_key[0].metadata[0].name
                key  = "LITELLM_API_KEY"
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
  # object, bool), which is neither a map nor a set of strings for for_each.
  # nonsensitive: the oauths secret marks the whole map sensitive, the keys
  # are not
  for_each = toset(nonsensitive(keys(local.instance_settings)))

  path   = "/api/settings/global/${each.key}"
  method = "POST"
  body   = { value = local.instance_settings[each.key] }

  depends_on = [helm_release.windmill, kubernetes_job_v1.customai]
}

# SSO creates instance users without workspace membership ("You are not a
# member of any workspace yet"), and on Community Edition the default
# "admins" workspace refuses anyone but superadmins ("The admins workspace is
# reserved for superadmins"). So SSO users get their own team workspace:
# created here, with auto-add on, which inserts every new user as a developer
# on their next login. Accounts created before auto-add was on need a manual
# add (invite_user). invite_all stays off: no SMTP, and group-scoped
# auto-assignment is Enterprise Edition. These endpoints answer plain text
# (windmill echoes a message), which no restful resource type can parse (same
# as customai above): a hash-named Job POSTs them, re-running only when a
# body changes. Create fails on an existing id, so the job only requires the
# workspace to exist afterwards.
locals {
  team_workspace = {
    id   = "apps"
    name = "Apps"
  }
  auto_add_body = {
    auto_add   = true
    invite_all = false
    operator   = false
  }
}

resource "kubernetes_job_v1" "auto_add" {
  metadata {
    name      = "windmill-auto-add-${substr(sha256(jsonencode({ workspace = local.team_workspace, body = local.auto_add_body })), 0, 8)}"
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
            # retry transient DNS/connect errors (curl exit 6/7) during cluster churn
            curl() { command curl --retry 6 --retry-all-errors --retry-delay 2 --connect-timeout 8 "$@"; }
            BASE=http://windmill-app.windmill.svc.cluster.local:8000
            AUTH="Authorization: Bearer $SUPERADMIN_SECRET"
            CT="Content-Type: application/json"
            WS=${jsonencode(local.team_workspace.id)}
            curl -s -o /dev/null -X POST "$BASE/api/workspaces/create" -H "$AUTH" -H "$CT" -d '${jsonencode(local.team_workspace)}'
            curl -sf -o /dev/null "$BASE/api/w/$WS/workspaces/list_ws_specific" -H "$AUTH"
            curl -sf -o /dev/null -X POST "$BASE/api/w/$WS/workspaces/edit_auto_invite" -H "$AUTH" -H "$CT" -d '${jsonencode(local.auto_add_body)}'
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

# One map for the OpenBao credential store (entry 'windmill'), including the
# embedded PostgreSQL credentials.
output "credentials" {
  description = "All generated Windmill credentials"
  sensitive   = true
  value = {
    url               = "https://${var.mesh_host}"
    postgres_password = module.windmill_postgres.credentials.password
    postgres_user     = module.windmill_postgres.credentials.user
    postgres_db       = module.windmill_postgres.credentials.database
  }
}

variable "credentials" {
  description = "Values read from OpenBao by the root module (superadmin_secret, postgres_password). Empty seeds the store from the local generators."
  type        = map(string)
  sensitive   = true
  default     = {}
}
