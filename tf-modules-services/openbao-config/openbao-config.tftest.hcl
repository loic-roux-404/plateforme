# Plan-level proof without a server: the ops login is read-only and bound to
# the ops team claim, entries map 1:1 to KV secrets, and no Dex client means
# no OIDC method (userpass only).

mock_provider "vault" {}

variables {
  mesh_host       = "openbao.mesh.kube.test"
  ops_group_claim = "org-404:ops-prod"
}

run "no_oidc_without_a_dex_client" {
  command = plan

  assert {
    condition     = length(vault_jwt_auth_backend.dex) == 0 && length(vault_jwt_auth_backend_role.ops) == 0
    error_message = "no OIDC method without the paas layer's openbao Dex client."
  }

  assert {
    condition     = length(vault_kv_secret_v2.entry) == 0
    error_message = "no entries by default."
  }
}

run "ops_login_is_read_only" {
  command = plan

  variables {
    oidc_client = {
      issuer        = "https://dex.kube.test"
      client_id     = "openbao"
      client_secret = "test-secret"
    }
    entries = {
      litellm  = { master_key = "sk-test", url = "https://litellm.mesh.kube.test" }
      supabase = { username = "admin", password = "test-password" }
    }
    oidc_discovery_ca_pem = "-----BEGIN CERTIFICATE-----test-root-----END CERTIFICATE-----"
  }

  assert {
    condition     = vault_jwt_auth_backend.dex[0].oidc_discovery_ca_pem == "-----BEGIN CERTIFICATE-----test-root-----END CERTIFICATE-----"
    error_message = "the discovery CA must reach the backend: OpenBao fetches the discovery document at write time, and locally Dex's pebble root is not in the image's bundle."
  }

  assert {
    condition     = alltrue([for r in data.vault_policy_document.ops_read.rule : length(setsubtract(toset(r.capabilities), toset(["read", "list"]))) == 0])
    error_message = "the ops policy must grant read and list only: editing an entry has to be refused."
  }

  assert {
    condition     = vault_jwt_auth_backend_role.ops[0].bound_claims.groups == "org-404:ops-prod"
    error_message = "only the ops team claim may get a token; an account outside it must be denied."
  }

  assert {
    condition     = toset(vault_jwt_auth_backend_role.ops[0].token_policies) == toset(["platform-read"])
    error_message = "the ops role carries the read-only policy, nothing else."
  }

  assert {
    condition     = contains(vault_jwt_auth_backend_role.ops[0].allowed_redirect_uris, "https://openbao.mesh.kube.test/ui/vault/auth/oidc/oidc/callback")
    error_message = "the Dex callback must be the mesh UI's OIDC callback path."
  }

  assert {
    condition     = vault_jwt_auth_backend.dex[0].oidc_discovery_url == "https://dex.kube.test"
    error_message = "the OIDC method must discover Dex, the platform's only identity provider."
  }

  assert {
    condition     = length(vault_kv_secret_v2.entry) == 2 && vault_kv_secret_v2.entry["litellm"].data_json == jsonencode({ master_key = "sk-test", url = "https://litellm.mesh.kube.test" })
    error_message = "one KV entry per service, written verbatim from the layer outputs."
  }

  assert {
    condition     = vault_kv_secret_v2.entry["litellm"].mount == "platform"
    error_message = "entries go to the mount the server's self-init created (paas layer)."
  }

  assert {
    condition     = vault_kv_secret_v2.entry["litellm"].delete_all_versions == false
    error_message = "credentials must stay recoverable: a destroy may only soft-delete."
  }
}
