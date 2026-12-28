# Credential authority: OpenBao holds the values, consumers read them back.
#
#   seed     — values that already exist elsewhere (one-time import, no rotation)
#   generate — service -> field -> bytes for NEW credentials; the entropy comes
#              from OpenBao itself (sys/tools/random, hex), never from Terraform
#
# The entry is written once, at creation, from seed + generated fields, then
# ignore_changes keeps Terraform out of it: a value rotated in the UI survives
# every later apply. Consumers read the live entry through the data source, so
# rotation propagates on the next apply of the consuming layer.
#
# Adding a field to an existing entry needs a targeted replace of that entry
# (or an edit in the UI) — ignore_changes will not merge it in by itself.

# Self-init only runs on an empty volume, so a grant added there never reaches
# a server that already has data. Own the bootstrap policy here: every apply
# converges it, and the login picks the new capabilities up on its next token.
# Keep in sync with the self-init copy in tf-modules-k8s/openbao.
resource "vault_policy" "terraform_admin" {
  count = var.manage_policy ? 1 : 0

  name = "terraform-admin"

  policy = <<-EOT
    path "sys/mounts" { capabilities = ["read", "list"] }
    path "sys/mounts/*" { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }
    path "sys/auth" { capabilities = ["read", "list"] }
    path "sys/auth/*" { capabilities = ["create", "read", "update", "delete", "list", "sudo"] }
    path "sys/policies/acl/*" { capabilities = ["create", "read", "update", "delete", "list"] }
    path "auth/token/create" { capabilities = ["create", "update"] }
    path "sys/tools/random/*" { capabilities = ["update"] }
    path "auth/oidc/*" { capabilities = ["create", "read", "update", "delete", "list"] }
    path "${var.mount}/*" { capabilities = ["create", "read", "update", "delete", "list", "patch"] }
  EOT
}

resource "vault_generic_endpoint" "entropy" {
  for_each = local.gen_specs

  path                 = "sys/tools/random/${each.value.bytes}"
  data_json            = jsonencode({ format = "hex" })
  disable_read         = true
  disable_delete       = true
  ignore_absent_fields = true
  # response fields are relative to the response's data object
  write_fields = ["random_bytes"]

  depends_on = [vault_policy.terraform_admin]
}

locals {
  services = setunion(keys(var.seed), keys(var.generate))

  # "service/field" -> bytes
  gen_specs = {
    for pair in flatten([
      for svc, fields in var.generate : [
        for field, bytes in fields : { key = "${svc}/${field}", svc = svc, field = field, bytes = bytes }
      ]
    ]) : pair.key => pair
  }

  generated = {
    for k, spec in local.gen_specs : k => vault_generic_endpoint.entropy[k].write_data["random_bytes"]
  }

  initial = {
    for svc in local.services : svc => merge(
      try(var.seed[svc], {}),
      { for k, v in local.generated : split("/", k)[1] => v if split("/", k)[0] == svc },
    )
  }
}

resource "vault_kv_secret_v2" "entry" {
  for_each = toset(nonsensitive(local.services))

  mount     = var.mount
  name      = each.key
  data_json = jsonencode(local.initial[each.key])

  # soft delete only: a destroy must leave the versions recoverable
  delete_all_versions = false

  lifecycle {
    ignore_changes = [data_json]
  }
}

# Read back AFTER the write: this is what consumers use, so a UI rotation is
# picked up on the next apply instead of being reverted to the seeded value.
data "vault_kv_secret_v2" "current" {
  for_each = toset(nonsensitive(local.services))

  mount      = var.mount
  name       = each.key
  depends_on = [vault_kv_secret_v2.entry]
}
