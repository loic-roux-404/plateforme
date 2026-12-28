# Plan-level proof without a server: seeded values are written verbatim (no
# rotation), new fields get their entropy from OpenBao, and a destroy stays
# recoverable.

mock_provider "vault" {}

# the endpoint's response is only known at apply; pin valid JSON so the
# generated value is decodable during the plan
override_resource {
  target          = vault_generic_endpoint.entropy
  override_during = plan
  values = {
    write_data = { random_bytes = "0123456789abcdef" }
  }
}

run "seed_is_written_verbatim" {
  command = plan

  variables {
    seed = {
      dex-clients = { windmill = "existing-secret", supabase = "existing-secret" }
    }
  }

  assert {
    condition     = vault_kv_secret_v2.entry["dex-clients"].data_json == jsonencode({ windmill = "existing-secret", supabase = "existing-secret" })
    error_message = "an imported value must be written unchanged: seeding may not rotate a live credential."
  }

  assert {
    condition     = length(vault_generic_endpoint.entropy) == 0
    error_message = "nothing is generated when every field is seeded."
  }

  assert {
    condition     = vault_kv_secret_v2.entry["dex-clients"].delete_all_versions == false
    error_message = "credentials must stay recoverable after a destroy."
  }

  # self-init only runs on an empty volume: the live policy must be converged
  # here, or a server with data never gains the entropy grant (403 on generate)
  assert {
    condition     = strcontains(vault_policy.terraform_admin.policy, "sys/tools/random/*")
    error_message = "the bootstrap policy must grant sys/tools/random on every apply, not only at self-init."
  }
}

run "new_fields_use_openbao_entropy" {
  command = plan

  variables {
    generate = {
      windmill = { admin_password = 24 }
    }
  }

  assert {
    condition     = vault_generic_endpoint.entropy["windmill/admin_password"].path == "sys/tools/random/24"
    error_message = "new credentials take their entropy from OpenBao, not from random_password."
  }

  assert {
    condition     = jsondecode(vault_generic_endpoint.entropy["windmill/admin_password"].data_json).format == "hex"
    error_message = "hex keeps the value safe for every chart (no shell/URI metacharacters)."
  }
}
