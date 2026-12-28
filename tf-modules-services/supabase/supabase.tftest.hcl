# Plan-level proof of the public ingress without a cluster. The chart values
# are asserted through local.generated_values: the random_passwords feed
# other keys, so helm_release values would be unknown at plan time. Studio
# is served by the NetBird reverse proxy (paas layer) dialing the Kong
# Service — this module renders no admin Ingress at all.
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}
mock_provider "tls" {}
mock_provider "external" {}

# the external generator is mocked (empty result map); feed known key material
# so the wiring assertions have concrete values to compare against
# the seed derivation is mocked too (same generator, raw inputs)
override_data {
  target = data.external.supabase_auth_keys_seed
  values = {
    result = {
      publishableKey = "sb_publishable_test"
      secretKey      = "sb_secret_test"
    }
  }
}

override_data {
  target = data.external.supabase_auth_keys
  values = {
    result = {
      publishableKey           = "sb_publishable_test"
      secretKey                = "sb_secret_test"
      anonKeyAsymmetric        = "anon.jwt.test"
      serviceRoleKeyAsymmetric = "service.jwt.test"
      anonKeyHs256             = "anon.hs256.test"
      serviceKeyHs256          = "service.hs256.test"
      jwtKeys                  = "[{\"kty\":\"EC\"}]"
      jwtJwks                  = "{\"keys\":[]}"
    }
  }
}

run "public_ingress_carries_only_api_paths" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
  }

  assert {
    condition = tolist([for p in local.generated_values.ingress.hosts[0].paths : p.path]) == tolist([
      "/auth/v1",
      "/rest/v1",
      "/storage/v1",
      "/realtime/v1",
      "/functions/v1",
    ])
    error_message = "the public host must carry exactly the public API paths"
  }

  assert {
    condition     = !contains([for p in local.generated_values.ingress.hosts[0].paths : p.path], "/")
    error_message = "the root path on the public host would reopen the Studio"
  }

  assert {
    condition     = alltrue([for p in local.generated_values.ingress.hosts[0].paths : p.pathType == "Prefix"])
    error_message = "every public path needs pathType = Prefix"
  }

  assert {
    condition     = local.generated_values.ingress.className == "nginx"
    error_message = "the chart key is className, not class; the public ingress keeps the public class"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/rewrite-target"] == null
    error_message = "the chart default rewrite-target: / must be nulled or the public API is rewritten to Studio"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["cert-manager.io/cluster-issuer"] == "letsencrypt-prod"
    error_message = "the public ingress must keep the cert-manager issuer"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-body-size"] == "50m"
    error_message = "storage uploads need a larger proxy body size"
  }

  assert {
    condition     = local.generated_values.ingress.annotations["nginx.ingress.kubernetes.io/proxy-read-timeout"] == "3600"
    error_message = "Realtime needs a long proxy read timeout"
  }

  assert {
    condition     = !contains(keys(local.generated_values.ingress.annotations), "nginx.ingress.kubernetes.io/allowlist-source-range")
    error_message = "the source-IP allowlist was removed: NetBird is the gate"
  }

  assert {
    condition     = local.kong_service_name == "supabase-supabase-kong"
    error_message = "the reverse-proxy target (paas layer) dials this Kong Service name — release + nameOverride"
  }
}

run "apikey_wires_asymmetric_and_keeps_legacy" {
  # apply: the mocked random/external values are unknown at plan time
  command = apply

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
  }

  assert {
    condition     = local.generated_values.secret.apikey.jwtKeys == data.external.supabase_auth_keys.result.jwtKeys
    error_message = "GOTRUE_JWT_KEYS must come from the signing-key generator"
  }

  assert {
    condition     = local.generated_values.secret.apikey.jwtJwks == data.external.supabase_auth_keys.result.jwtJwks
    error_message = "the verifier JWKS must come from the signing-key generator"
  }

  assert {
    condition     = local.generated_values.secret.apikey.publishableKey == data.external.supabase_auth_keys.result.publishableKey
    error_message = "the publishable sb_ key must be wired into secret.apikey"
  }

  assert {
    condition     = local.generated_values.secret.jwt.secret == random_password.supabase_jwt_secret.result
    error_message = "the legacy HS256 secret must stay: old sessions and keys keep verifying"
  }

  assert {
    condition     = local.generated_values.secret.jwt.serviceKey == data.external.supabase_auth_keys.result.serviceKeyHs256
    error_message = "SERVICE_KEY must be the real-HMAC HS256 JWT: storage's S3 protocol verifies it with verifyJWT"
  }

  assert {
    condition     = local.generated_values.deployment.kong.podAnnotations["checksum/supabase-apikeys"] == local.apikey_hash
    error_message = "Kong reads secret.apikey only at pod start: the key hash must roll it on key changes"
  }

  assert {
    condition     = local.generated_values.deployment.functions.podAnnotations["checksum/supabase-apikeys"] == local.apikey_hash
    error_message = "functions reads secret.apikey only at pod start: the key hash must roll it on key changes"
  }
}

run "ai_off_without_gateway" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
  }

  assert {
    condition     = !contains([for e in local.generated_values.environment.studio : e.name], "OPENAI_BASE_URL")
    error_message = "no OPENAI_BASE_URL without the gateway"
  }

  assert {
    condition     = local.generated_values.secret.dashboard.openAiApiKey == ""
    error_message = "empty OPENAI_API_KEY keeps the Studio assistant off"
  }

  assert {
    condition     = [for e in local.generated_values.environment.auth : e if e.name == "API_EXTERNAL_URL"][0].value == "https://supabase.example.com/auth/v1"
    error_message = "API_EXTERNAL_URL needs /auth/v1 or the custom OIDC callback lands on an unrouted /callback"
  }
}

run "ai_wiring" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
    litellm_base_url            = "http://litellm.litellm.svc.cluster.local:4000/v1"
    litellm_api_key             = "sk-test-master-key"
  }

  assert {
    condition     = [for e in local.generated_values.environment.studio : e if e.name == "OPENAI_BASE_URL"][0].value == "http://litellm.litellm.svc.cluster.local:4000/v1"
    error_message = "the Studio assistant must point at the in-cluster gateway"
  }

  assert {
    condition     = local.generated_values.secret.dashboard.openAiApiKey == "sk-test-master-key"
    error_message = "the gateway master key must land in secret.dashboard.openAiApiKey (chart renders OPENAI_API_KEY from it)"
  }
}

run "storage_rides_minio_s3_backend" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
    persistence_minio_size      = "20Gi"
  }

  assert {
    condition     = local.generated_values.deployment.minio.enabled == true
    error_message = "storage-api needs deployment.minio.enabled or it stays on the file backend"
  }

  assert {
    condition     = local.generated_values.deployment.minio.podSecurityContext.fsGroup == 65532
    error_message = "Chainguard minio (UID 65532) crashloops on a root-owned Longhorn volume without fsGroup"
  }

  assert {
    condition = toset([for e in local.generated_values.environment.storage : e.name]) == toset([
      "REQUEST_ALLOW_X_FORWARDED_PATH", "FILE_SIZE_LIMIT", "FILE_STORAGE_BACKEND_PATH",
      "TENANT_ID", "REGION", "GLOBAL_S3_BUCKET", "ENABLE_IMAGE_TRANSFORMATION",
      "STORAGE_PUBLIC_URL",
    ])
    error_message = "environment.storage must mirror the chart's seven defaults plus STORAGE_PUBLIC_URL: our list replaces them wholesale, and the template hardcodes STORAGE_BACKEND/GLOBAL_S3_ENDPOINT/AWS_* (duplicates reject the deployment)"
  }

  assert {
    condition     = [for e in local.generated_values.environment.storage : e.value if e.name == "REGION"][0] == "us-east-1"
    error_message = "sigv4 clients must sign with the chart REGION — the stub default breaks them"
  }

  assert {
    condition     = [for e in local.generated_values.environment.storage : e.value if e.name == "GLOBAL_S3_BUCKET"][0] == "supabase-storage"
    error_message = "init-bucket runs mc mb $GLOBAL_S3_BUCKET — the stub default must be replaced"
  }

  assert {
    condition     = [for e in local.generated_values.environment.storage : e.value if e.name == "STORAGE_PUBLIC_URL"][0] == "https://supabase.example.com"
    error_message = "sigv4 verifies against STORAGE_PUBLIC_URL's host — without it Kong's X-Forwarded-Port breaks every S3 signature"
  }

  assert {
    condition     = local.generated_values.image.minio.tag != "latest" && local.generated_values.image.minioClient.tag != "latest-dev"
    error_message = "Chainguard images must stay digest-pinned: latest drifts under a running release"
  }

  assert {
    condition     = local.generated_values.persistence.minio.size == "20Gi"
    error_message = "the minio PVC size input must reach persistence.minio"
  }

  assert {
    condition     = local.minio_service_name == "supabase-supabase-minio"
    error_message = "the in-cluster S3 endpoint output dials this Service name — release + chart name"
  }
}

run "missing_master_key_rejected" {
  command = plan

  variables {
    domain                      = "supabase.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    smtp_host                   = "smtp.example.com"
    smtp_port                   = 587
    smtp_user                   = "supabase"
    smtp_pass                   = "test"
    litellm_base_url            = "http://litellm.litellm.svc.cluster.local:4000/v1"
    litellm_api_key             = ""
  }

  expect_failures = [helm_release.supabase]
}
