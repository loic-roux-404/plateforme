resource "kubernetes_namespace_v1" "supabase" {
  metadata {
    name = var.namespace
  }
}

resource "random_password" "supabase_jwt_secret" {
  length  = 40
  special = false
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

# Same derivation from the RAW generators, for the store seed only: the
# effective values above read back from OpenBao, so using them here would
# close a cycle (module output -> store write -> read -> module input).
data "external" "supabase_auth_keys_seed" {
  program = ["node", "${path.module}/auth-keys.js"]
  query = {
    jwt_secret         = random_password.supabase_jwt_secret.result
    private_key_pem    = tls_private_key.supabase_jwt_signing.private_key_pem
    publishable_random = random_password.supabase_publishable_key_random.result
    secret_random      = random_password.supabase_secret_key_random.result
  }
}

data "external" "supabase_auth_keys" {
  program = ["node", "${path.module}/auth-keys.js"]
  query = {
    jwt_secret         = local.supabase_jwt_secret
    private_key_pem    = local.cred_jwt_signing_private_key
    publishable_random = local.cred_publishable_random
    secret_random      = local.cred_secret_random
  }
}

locals {
  supabase_jwt_secret = local.cred_jwt_secret
  # real HS256 signatures (auth-keys.js): storage's S3 protocol verifies
  # SERVICE_KEY as a JWT — a random suffix fails verifyJWT
  supabase_anon_key    = data.external.supabase_auth_keys.result.anonKeyHs256
  supabase_service_key = data.external.supabase_auth_keys.result.serviceKeyHs256

  # Kong and functions read secret.apikey only at pod start, and the chart's
  # pod checksum covers just the config template — this hash rolls them on any
  # key change, otherwise they keep serving the previous keys
  apikey_hash = sha256(jsonencode([
    for k in ["publishableKey", "secretKey", "anonKeyAsymmetric", "serviceRoleKeyAsymmetric"] :
    data.external.supabase_auth_keys.result[k]
  ]))

  db_service_name = "supabase-supabase-db" # release.name + "-supabase-db"

  # chart helper: release `supabase` + chart name `supabase-minio` →
  # `supabase-supabase-minio` (same pattern as kong below)
  minio_service_name = "supabase-supabase-minio"

  # sigv4 clients (DuckDB httpfs, aws-cli) must sign with this exact region:
  # storage-api rejects a REGION mismatch on the S3 protocol endpoint.
  s3_region = "us-east-1"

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
        password = local.cred_db_password
        database = "supabase-pg"
      }
      analytics = {
        publicAccessToken  = local.cred_analytics_public_token
        privateAccessToken = local.cred_analytics_private_token
      }
      # the auth deployment reads SMTP credentials from this secret, not from
      # environment.auth
      smtp = {
        username = var.smtp_user
        password = var.smtp_pass
      }
      dashboard = {
        username = local.cred_dashboard_username
        password = local.cred_dashboard_password
        # Studio AI assistant key (chart renders OPENAI_API_KEY from this).
        # Empty = assistant off; the gateway master key when litellm is on.
        openAiApiKey = var.litellm_api_key
      }
      s3 = {
        keyId     = local.cred_s3_key_id
        accessKey = local.cred_s3_access_key
      }
      realtime = {
        secretKeyBase = local.cred_realtime_secret_key_base
      }
      meta = {
        cryptoKey = local.cred_meta_crypto_key
      }
      minio = {
        user     = "supa-storage"
        password = local.cred_minio_password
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
      # mirrors environment.storage from chart 0.8.0 values.yaml (our list
      # REPLACES the chart defaults wholesale). STORAGE_BACKEND,
      # GLOBAL_S3_ENDPOINT, GLOBAL_S3_FORCE_PATH_STYLE and AWS_* are hardcoded
      # in the storage template when deployment.minio.enabled — listing them
      # here duplicates env keys and the apiserver rejects the deployment.
      storage = [
        for k, v in {
          REQUEST_ALLOW_X_FORWARDED_PATH = "true"
          FILE_SIZE_LIMIT                = "52428800"
          FILE_STORAGE_BACKEND_PATH      = "/var/lib/storage"
          TENANT_ID                      = "stub"
          REGION                         = local.s3_region
          # backing bucket for ALL storage-api objects (init-bucket mc mb);
          # the operator-facing buckets live in supabase-config, not here
          GLOBAL_S3_BUCKET            = "supabase-storage"
          ENABLE_IMAGE_TRANSFORMATION = "true"
          # sigv4 host canonicalization: Kong overwrites X-Forwarded-Port with
          # its proxy port (8000), so storage verifies host:8000 while clients
          # sign the bare host -> SignatureDoesNotMatch. publicUrl.host wins.
          STORAGE_PUBLIC_URL = "https://${var.domain}"
        } : { name = k, value = tostring(v) }
      ]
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
      # storage-api rides the S3 backend on the in-chart MinIO: the template
      # then sets STORAGE_BACKEND=s3 + GLOBAL_S3_ENDPOINT and seeds the backing
      # bucket. file→s3 copies nothing — only safe while storage holds 0 objects.
      minio = {
        enabled = true
        # Chainguard minio runs as UID/GID 65532; a fresh Longhorn ext4 volume
        # is root:root 755 — without fsGroup the kubelet never chowns it and
        # minio crashloops on /data writes (helm atomic then rolls back).
        podSecurityContext = {
          fsGroup = 65532
        }
      }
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

    # Chainguard's free tier publishes only latest/latest-dev (no dated tags):
    # pin by digest instead. Both are multi-arch indexes (amd64+arm64).
    # Bump = re-resolve: curl cgr.dev/v2/chainguard/minio/manifests/latest
    image = {
      minio = {
        tag = "latest@sha256:c993248207127cc1e7d551822093bfc1c23b11b23fa27dea9b97544de95571b7"
      }
      minioClient = {
        tag = "latest-dev@sha256:683c16c80ccf9d4dfc137a6746edf533eafcc38e82145d69410cc153c47dfd0a"
      }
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
  value       = local.cred_dashboard_username
  sensitive   = true
}

output "supabase_dashboard_password" {
  description = "Supabase Studio (Kong basic-auth) password"
  value       = local.cred_dashboard_password
  sensitive   = true
}

output "supabase_publishable_key" {
  description = "Client-side API key (sb_publishable_...) — supabase-js apikey, replaces the legacy anon key"
  value       = data.external.supabase_auth_keys.result.publishableKey
  sensitive   = true
}

# Plan-known twin for provider configuration: the effective key above reads
# back from OpenBao and is unknown while the store entry is being created,
# which left the supabase REST provider with no apikey ("No API key found").
# Same value — derived from the raw generators.
output "supabase_secret_key_seed" {
  description = "Service key derived from the local generators (plan-known). For provider config only."
  value       = data.external.supabase_auth_keys_seed.result.secretKey
  sensitive   = true
}

output "supabase_secret_key" {
  description = "Server-side API key (sb_secret_...) — bypasses RLS, never ship to a browser"
  value       = data.external.supabase_auth_keys.result.secretKey
  sensitive   = true
}

# Every generated credential in one map: the apps layer writes it as the
# OpenBao entry 'supabase', so the store holds the whole service, not just
# the Studio login. Values are unchanged — this only publishes them.
output "credentials" {
  description = "All generated Supabase credentials (OpenBao entry 'supabase')"
  sensitive   = true
  value = {
    jwt_secret               = random_password.supabase_jwt_secret.result
    jwt_signing_private_key  = tls_private_key.supabase_jwt_signing.private_key_pem
    db_user                  = random_password.supabase_db_user.result
    db_password              = random_password.supabase_db_password.result
    analytics_public_token   = random_password.supabase_analytics_public_token.result
    analytics_private_token  = random_password.supabase_analytics_private_token.result
    realtime_secret_key_base = random_password.supabase_realtime_secret_key_base.result
    meta_crypto_key          = random_password.supabase_meta_crypto_key.result
    minio_user               = "supa-storage"
    minio_password           = random_password.supabase_minio_password.result
    minio_endpoint           = "http://${local.minio_service_name}:9000"
    dashboard_username       = random_password.supabase_dashboard_username.result
    dashboard_password       = random_password.supabase_dashboard_password.result
    s3_key_id                = random_password.supabase_s3_key_id.result
    s3_access_key            = random_password.supabase_s3_access_key.result
    s3_region                = local.s3_region
    s3_endpoint              = "https://${var.domain}/storage/v1/s3"
    publishable_random       = random_password.supabase_publishable_key_random.result
    secret_random            = random_password.supabase_secret_key_random.result
    publishable_key          = data.external.supabase_auth_keys_seed.result.publishableKey
    secret_key               = data.external.supabase_auth_keys_seed.result.secretKey
  }
}

output "supabase_s3" {
  description = "S3 access for lakehouse clients (DuckDB httpfs, aws-cli). key_id/access_key sign against the public storage-api endpoint (region must match); minio_user/minio_password against the in-cluster MinIO endpoint. S3 keys bypass storage RLS — server-side only."
  value = {
    key_id         = local.cred_s3_key_id
    access_key     = local.cred_s3_access_key
    region         = local.s3_region
    endpoint       = "https://${var.domain}/storage/v1/s3"
    minio_endpoint = "http://${local.minio_service_name}:9000"
    minio_user     = local.generated_values.secret.minio.user
    minio_password = local.cred_minio_password
  }
  sensitive = true
}


# Store wins: OpenBao is authoritative once the entry exists; the legacy
# generator below is only the seed for a fresh environment.
locals {
  cred_jwt_secret               = try(var.credentials["jwt_secret"], random_password.supabase_jwt_secret.result)
  cred_db_user                  = try(var.credentials["db_user"], random_password.supabase_db_user.result)
  cred_db_password              = try(var.credentials["db_password"], random_password.supabase_db_password.result)
  cred_analytics_public_token   = try(var.credentials["analytics_public_token"], random_password.supabase_analytics_public_token.result)
  cred_analytics_private_token  = try(var.credentials["analytics_private_token"], random_password.supabase_analytics_private_token.result)
  cred_realtime_secret_key_base = try(var.credentials["realtime_secret_key_base"], random_password.supabase_realtime_secret_key_base.result)
  cred_meta_crypto_key          = try(var.credentials["meta_crypto_key"], random_password.supabase_meta_crypto_key.result)
  cred_minio_password           = try(var.credentials["minio_password"], random_password.supabase_minio_password.result)
  cred_dashboard_username       = try(var.credentials["dashboard_username"], random_password.supabase_dashboard_username.result)
  cred_dashboard_password       = try(var.credentials["dashboard_password"], random_password.supabase_dashboard_password.result)
  cred_s3_key_id                = try(var.credentials["s3_key_id"], random_password.supabase_s3_key_id.result)
  cred_s3_access_key            = try(var.credentials["s3_access_key"], random_password.supabase_s3_access_key.result)
  cred_publishable_random       = try(var.credentials["publishable_random"], random_password.supabase_publishable_key_random.result)
  cred_secret_random            = try(var.credentials["secret_random"], random_password.supabase_secret_key_random.result)
  cred_jwt_signing_private_key  = try(var.credentials["jwt_signing_private_key"], tls_private_key.supabase_jwt_signing.private_key_pem)
}

variable "credentials" {
  description = "Values read from OpenBao by the root module. Empty on a fresh environment: the local generators seed the store instead."
  type        = map(string)
  sensitive   = true
  default     = {}
}
