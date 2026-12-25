# Plan-level proof of the REST wiring without a cluster: the Dex provider
# must be a CRUD restful_resource with the custom: prefix and a write-only
# secret, buckets map 1:1, and nothing Dex-related may exist without a client.
mock_provider "restful" {}

run "no_oidc_without_client" {
  command = plan

  assert {
    condition     = length(restful_resource.dex_oidc) == 0
    error_message = "no custom provider without a Dex client"
  }

  assert {
    condition     = length(restful_resource.bucket) == 0
    error_message = "no buckets by default"
  }
}

run "dex_oidc_wiring" {
  command = plan

  variables {
    oidc_client = {
      client_id     = "supabase"
      client_secret = "test-secret"
      issuer        = "https://dex.example.com"
    }
  }

  assert {
    condition     = restful_resource.dex_oidc[0].body.identifier == "custom:dex"
    error_message = "GoTrue requires the custom: identifier prefix"
  }

  assert {
    condition     = restful_resource.dex_oidc[0].body.issuer == "https://dex.example.com"
    error_message = "the provider must point at the Dex issuer"
  }

  assert {
    condition     = contains(restful_resource.dex_oidc[0].write_only_attrs, "client_secret")
    error_message = "client_secret is never returned by GET and must be write-only"
  }

  assert {
    condition     = restful_resource.dex_oidc[0].update_method == "PUT"
    error_message = "GoTrue updates custom providers with PUT by identifier"
  }
}

run "buckets_wiring" {
  command = plan

  variables {
    buckets = {
      avatars = { public = true }
      docs    = { file_size_limit = 1048576, allowed_mime_types = ["application/pdf"] }
    }
  }

  assert {
    condition     = restful_resource.bucket["avatars"].body.public == true
    error_message = "bucket public flag must pass through"
  }

  assert {
    condition     = restful_resource.bucket["docs"].body.file_size_limit == 1048576
    error_message = "bucket size limit must pass through"
  }

  assert {
    condition     = restful_resource.bucket["docs"].body.allowed_mime_types == tolist(["application/pdf"])
    error_message = "bucket mime allowlist must pass through"
  }

  assert {
    condition     = length(restful_operation.pgvector) == 1
    error_message = "pgvector bootstrap is on by default"
  }
}

run "pgvector_off" {
  command = plan

  variables {
    enable_pgvector = false
  }

  assert {
    condition     = length(restful_operation.pgvector) == 0
    error_message = "no SQL bootstrap when pgvector is off"
  }
}