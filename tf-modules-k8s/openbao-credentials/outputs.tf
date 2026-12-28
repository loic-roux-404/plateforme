output "values" {
  description = "service -> field -> value, read live from OpenBao (a UI rotation shows up here)"
  sensitive   = true
  value       = { for svc, d in data.vault_kv_secret_v2.current : svc => d.data }
}

output "generated_fields" {
  description = "Fields OpenBao generated for this store (service/field). Values are minted once, at entry creation."
  value       = sort(keys(local.gen_specs))
}
