
data "gandi_domain" "k3s_domain" {
  name = var.domain
}

resource "gandi_livedns_record" "www" {
  # *.mesh resolves publicly to the node so Let's Encrypt HTTP-01 can issue the
  # mesh hosts' certificates; mesh devices resolve them via the NetBird zone.
  for_each = toset(["@", "*", "*.mesh"])
  zone     = data.gandi_domain.k3s_domain.id
  name     = each.key
  type     = "A"
  ttl      = 3600
  values   = [var.target_ip]
}
