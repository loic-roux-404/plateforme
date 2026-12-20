resource "kubernetes_namespace_v1" "supabase" {
  metadata {
    name = var.namespace
  }
}

resource "random_password" "supabase_jwt_secret" {
  length  = 40
  special = false
}

resource "random_password" "supabase_anon_key_suffix" {
  length           = 43
  special          = true
  override_special = "_-"
}

resource "random_password" "supabase_service_key_suffix" {
  length           = 43
  special          = true
  override_special = "_-"
}

resource "random_password" "supabase_db_user" {
  length  = 16
  special = false
}

resource "random_password" "supabase_db_password" {
  length = 32
  # URI-safe only: the chart feeds the raw value to pg-meta (no passwordEncoded
  # key), which builds a connection URI — '@', ':', '/', '?', '#', '%' in the
  # password make it authenticate with a truncated password (28P01).
  special = false
}

resource "random_password" "supabase_analytics_public_token" {
  length  = 40
  special = false
}

resource "random_password" "supabase_analytics_private_token" {
  length  = 40
  special = false
}

resource "random_password" "supabase_realtime_secret_key_base" {
  # Phoenix SECRET_KEY_BASE — chart docs say: openssl rand -base64 64
  length  = 64
  special = true
}

resource "random_password" "supabase_meta_crypto_key" {
  # Chart docs say: openssl rand -hex 32 → 64 hex chars, lowercase alphanumeric
  length  = 64
  special = false
  upper   = false
}

resource "random_password" "supabase_minio_password" {
  length  = 24
  special = false
}

resource "random_password" "supabase_dashboard_username" {
  length  = 12
  special = false
}

resource "random_password" "supabase_dashboard_password" {
  length  = 24
  special = true
  # Copy-safe: the chart substitutes this into Kong's config with sed and the
  # operator pastes it into a browser prompt; '$', '<', quotes and '|' break
  # shell/JSON/sed handling.
  override_special = "_-"
}

resource "random_password" "supabase_s3_key_id" {
  length  = 32
  special = false
  upper   = false
}

resource "random_password" "supabase_s3_access_key" {
  length  = 64
  special = false
  upper   = false
}

# New API keys + ES256 asymmetric auth (self-hosted-auth-keys guide). The chart
# wires secret.apikey.* into GoTrue (GOTRUE_JWT_KEYS), PostgREST/Realtime/
# Storage (JWKS) and Kong (sb_ keyauth credentials swapped to ES256 JWTs).
resource "tls_private_key" "supabase_jwt_signing" {
  algorithm   = "ECDSA"
  ecdsa_curve = "P256"
}

# base64url charset, same as upstream's randomBytes(17).base64url.slice(0, 22)
resource "random_password" "supabase_publishable_key_random" {
  length           = 22
  special          = true
  override_special = "-_"
}

resource "random_password" "supabase_secret_key_random" {
  length           = 22
  special          = true
  override_special = "-_"
}

data "external" "supabase_auth_keys" {
  program = ["node", "${path.module}/auth-keys.js"]
  query = {
    jwt_secret         = local.supabase_jwt_secret
    private_key_pem    = tls_private_key.supabase_jwt_signing.private_key_pem
    publishable_random = random_password.supabase_publishable_key_random.result
    secret_random      = random_password.supabase_secret_key_random.result
  }
}

locals {
  supabase_jwt_secret  = random_password.supabase_jwt_secret.result
  supabase_anon_key    = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNzc0MTM0MDAwLCJleHAiOjE5MzE5MDA0MDB9.${random_password.supabase_anon_key_suffix.result}"
  supabase_service_key = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwiaXNzIjoic3VwYWJhc2UiLCJpYXQiOjE3NzQxMzQwMDAsImV4cCI6MTkzMTkwMDQwMH0.${random_password.supabase_service_key_suffix.result}"

  # Kong and functions read secret.apikey only at pod start, and the chart's
  # pod checksum covers just the config template — this hash rolls them on any
  # key change, otherwise they keep serving the previous keys
  apikey_hash = sha256(jsonencode([
    for k in ["publishableKey", "secretKey", "anonKeyAsymmetric", "serviceRoleKeyAsymmetric"] :
    data.external.supabase_auth_keys.result[k]
  ]))

  db_service_name = "supabase-supabase-db" # release.name + "-supabase-db"

  # chart helper: release `supabase` + kong nameOverride `supabase-kong` →
  # `supabase-supabase-kong` (the release name does not contain the override)
  kong_service_name = "supabase-supabase-kong"

  generated_values = {
    secret = {
      jwt = {
        anonKey    = local.supabase_anon_key
        serviceKey = local.supabase_service_key
        secret     = local.supabase_jwt_secret
      }
      # legacy HS256 keys stay: the JWKS carries the symmetric secret too, so
      # existing clients and sessions keep working alongside the sb_ keys
      apikey = {
        publishableKey           = data.external.supabase_auth_keys.result.publishableKey
        secretKey                = data.external.supabase_auth_keys.result.secretKey
        anonKeyAsymmetric        = data.external.supabase_auth_keys.result.anonKeyAsymmetric
        serviceRoleKeyAsymmetric = data.external.supabase_auth_keys.result.serviceRoleKeyAsymmetric
        jwtKeys                  = data.external.supabase_auth_keys.result.jwtKeys
        jwtJwks                  = data.external.supabase_auth_keys.result.jwtJwks
      }
      db = {
        # direct values: `secretRefKey` is a *key-name remapping* map for
        # existing secrets (secretRef), not where the value goes
        password = random_password.supabase_db_password.result
        database = "supabase-pg"
      }
      analytics = {
        publicAccessToken  = random_password.supabase_analytics_public_token.result
        privateAccessToken = random_password.supabase_analytics_private_token.result
      }
      # the auth deployment reads SMTP credentials from this secret, not from
      # environment.auth
      smtp = {
        username = var.smtp_user
        password = var.smtp_pass
      }
      dashboard = {
        username = random_password.supabase_dashboard_username.result
        password = random_password.supabase_dashboard_password.result
        # Studio AI assistant key (chart renders OPENAI_API_KEY from this).
        # Empty = assistant off; the gateway master key when litellm is on.
        openAiApiKey = var.litellm_api_key
      }
      s3 = {
        keyId     = random_password.supabase_s3_key_id.result
        accessKey = random_password.supabase_s3_access_key.result
      }
      realtime = {
        secretKeyBase = random_password.supabase_realtime_secret_key_base.result
      }
      meta = {
        cryptoKey = random_password.supabase_meta_crypto_key.result
      }
      minio = {
        user     = "supa-storage"
        password = random_password.supabase_minio_password.result
      }
    }

    persistence = {
      # a fresh ext4 volume contains lost+found, so the chart's "volume empty"
      # check skips seeding /etc/postgresql-custom and postgres dies on missing
      # config files — use the image's baked config instead
      pgsodium = {
        enabled = false
      }
      db = {
        storageClassName = var.storage_class
        size             = var.persistence_db_size
      }
      storage = {
        storageClassName = var.storage_class
        size             = var.persistence_db_size
      }
      minio = {
        storageClassName = var.storage_class
        size             = var.persistence_minio_size
      }
      imgproxy = {
        storageClassName = var.storage_class
        size             = var.persistence_size
      }
      functions = {
        storageClassName = var.storage_class
        size             = var.persistence_size
      }
      snippets = {
        storageClassName = var.storage_class
        size             = var.persistence_size
      }
      deno = {
        storageClassName = var.storage_class
        size             = var.persistence_size
      }
    }

    environment = {
      # chart >=0.8 renders env as a list of {name, value} maps (0.5.x took maps)
      # and our list REPLACES the chart defaults wholesale — so the baseline
      # below mirrors environment.auth from the chart's values.yaml. Missing
      # API_EXTERNAL_URL makes GoTrue exit fatally.
      auth = [
        for k, v in merge(
          {
            # /auth/v1 suffix is mandatory: GoTrue builds a custom OIDC
            # provider's callback as API_EXTERNAL_URL + "/callback", and only
            # /auth/v1/callback is an open Kong route. Mailer URL paths are
            # absolute, so they keep resolving against the bare host.
            API_EXTERNAL_URL                        = "https://${var.domain}/auth/v1"
            GOTRUE_API_HOST                         = "0.0.0.0"
            GOTRUE_API_PORT                         = "9999"
            GOTRUE_SITE_URL                         = "https://${var.domain}"
            GOTRUE_DISABLE_SIGNUP                   = "false"
            GOTRUE_JWT_DEFAULT_GROUP_NAME           = "authenticated"
            GOTRUE_JWT_ADMIN_ROLES                  = "service_role"
            GOTRUE_JWT_AUD                          = "authenticated"
            GOTRUE_JWT_EXP                          = "3600"
            GOTRUE_EXTERNAL_EMAIL_ENABLED           = "true"
            GOTRUE_MAILER_AUTOCONFIRM               = "true"
            GOTRUE_EXTERNAL_ANONYMOUS_USERS_ENABLED = "false"
            GOTRUE_SMTP_ADMIN_EMAIL                 = var.smtp_user
            GOTRUE_SMTP_HOST                        = var.smtp_host
            GOTRUE_SMTP_PORT                        = tostring(var.smtp_port)
            GOTRUE_EXTERNAL_PHONE_ENABLED           = "false"
            GOTRUE_SMS_AUTOCONFIRM                  = "false"
            GOTRUE_SMTP_SENDER_NAME                 = "noreply"
            GOTRUE_MAILER_URLPATHS_INVITE           = "/auth/v1/verify"
            GOTRUE_MAILER_URLPATHS_CONFIRMATION     = "/auth/v1/verify"
            GOTRUE_MAILER_URLPATHS_RECOVERY         = "/auth/v1/verify"
            GOTRUE_MAILER_URLPATHS_EMAIL_CHANGE     = "/auth/v1/verify"
          },
          # GOTRUE_JWT_SECRET / GOTRUE_SMTP_{USER,PASS} / DB_* are hardcoded in
          # the auth template (from secret.*) — repeating them duplicates env
          # keys and the apiserver rejects the deployment
          {
            # Explicit origin globs the GoTrue redirect policy accepts. The module
            # always allows the app's own origin first, then any extra origins.
            GOTRUE_URI_ALLOW_LIST = join(",", concat(["https://${var.domain}/**"], var.github_redirect_allow_list))
          },
          var.github_oauth_enabled ? {
            GOTRUE_EXTERNAL_GITHUB_ENABLED      = "true"
            GOTRUE_EXTERNAL_GITHUB_CLIENT_ID    = var.github_client_id
            GOTRUE_EXTERNAL_GITHUB_SECRET       = var.github_client_secret
            GOTRUE_EXTERNAL_GITHUB_REDIRECT_URI = "https://${var.domain}/auth/v1/callback"
            } : {
            GOTRUE_EXTERNAL_GITHUB_ENABLED = "false"
          }
        ) : { name = k, value = tostring(v) }
      ]
      # the studio deployment template already renders SUPABASE_URL,
      # STUDIO_PG_META_URL, POSTGRES_{HOST,PORT,DB,PASSWORD}, PG_META_CRYPTO_KEY
      # and OPENAI_API_KEY itself — listing them here duplicates the env keys
      # and the apiserver rejects the deployment
      studio = [
        for k, v in merge(
          {
            SUPABASE_PUBLIC_URL             = "https://${var.domain}"
            NEXT_PUBLIC_ENABLE_LOGS         = true
            NEXT_ANALYTICS_BACKEND_PROVIDER = "postgres"
          },
          # Studio's AI assistant (@ai-sdk/openai) reads OPENAI_BASE_URL from
          # the env; OPENAI_API_KEY comes from secret.dashboard.openAiApiKey.
          # The gateway owns the provider keys, like windmill's ai_config.
          var.litellm_base_url != "" ? { OPENAI_BASE_URL = var.litellm_base_url } : {}
        ) : { name = k, value = tostring(v) }
      ]
    }

    # chart bug: init-pgsodium always mounts the pgsodium volume, even with
    # persistence.pgsodium disabled (-> invalid pod). Supply an emptyDir under
    # that name: the init container then seeds it from the image and the main
    # container uses the image's baked /etc/postgresql-custom.
    deployment = {
      db = {
        volumes = [
          {
            name     = "pgsodium"
            emptyDir = {}
          }
        ]
      }
      kong = {
        podAnnotations = {
          "checksum/supabase-apikeys" = local.apikey_hash
        }
      }
      functions = {
        podAnnotations = {
          "checksum/supabase-apikeys" = local.apikey_hash
        }
      }
    }

    ingress = {
      enabled = true
      annotations = {
        "cert-manager.io/cluster-issuer" = var.cert_manager_cluster_issuer
        # the chart default map carries `rewrite-target: /`, which would
        # rewrite every public API request to / (Studio); null drops it
        "nginx.ingress.kubernetes.io/rewrite-target"     = null
        "nginx.ingress.kubernetes.io/proxy-body-size"    = "50m"
        "nginx.ingress.kubernetes.io/proxy-read-timeout" = "3600"
      }
      className = var.k8s_ingress_class
      tls = [
        {
          secretName = "${var.domain}-tls"
          hosts      = [var.domain]
        }
      ]
      hosts = [
        {
          host = "${var.domain}"
          paths = [
            for p in var.public_paths : {
              path     = p
              pathType = "Prefix"
            }
          ]
        }
      ]
    }

    imgproxy = {
      persistence = {
        enabled          = true
        storageClassName = var.storage_class
        size             = var.persistence_size
      }
    }
  }
}

resource "helm_release" "supabase" {
  name      = "supabase"
  namespace = kubernetes_namespace_v1.supabase.metadata[0].name

  lifecycle {
    precondition {
      condition     = var.litellm_base_url == "" || var.litellm_api_key != ""
      error_message = "litellm_api_key (gateway master key) is required when litellm_base_url is set."
    }
  }

  repository = "https://supabase-community.github.io/supabase-kubernetes"
  chart      = "supabase"
  version    = var.chart_version

  timeout          = 900 # 61 resources / ~12 pods: cold image pulls exceed 300s
  wait_for_jobs    = true
  atomic           = true
  take_ownership   = true
  upgrade_install  = true
  create_namespace = false

  values = [
    yamlencode(local.generated_values)
  ]
}

# Studio is served by the NetBird reverse proxy (paas layer) on
# supabase.mesh.<domain>, dialing the Kong Service directly. The public
# chart Ingress above keeps only the API paths.
output "supabase_database_password" {
  value     = random_password.supabase_db_password
  sensitive = true
}

output "supabase_database_user" {
  value     = random_password.supabase_db_user
  sensitive = true
}

output "supabase_db_service_name" {
  value = local.db_service_name
}

output "supabase_dashboard_username" {
  description = "Supabase Studio (Kong basic-auth) username"
  value       = random_password.supabase_dashboard_username.result
  sensitive   = true
}

output "supabase_dashboard_password" {
  description = "Supabase Studio (Kong basic-auth) password"
  value       = random_password.supabase_dashboard_password.result
  sensitive   = true
}

output "supabase_publishable_key" {
  description = "Client-side API key (sb_publishable_...) — supabase-js apikey, replaces the legacy anon key"
  value       = data.external.supabase_auth_keys.result.publishableKey
  sensitive   = true
}

output "supabase_secret_key" {
  description = "Server-side API key (sb_secret_...) — bypasses RLS, never ship to a browser"
  value       = data.external.supabase_auth_keys.result.secretKey
  sensitive   = true
}
