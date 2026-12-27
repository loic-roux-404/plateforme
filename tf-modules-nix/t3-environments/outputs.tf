output "environments" {
  description = "Connection endpoints per environment: the URL clients use and the declared exposure."
  value = {
    for k, e in var.environments : k => {
      name     = e.name
      url      = e.url
      exposure = e.exposure
    }
  }
}

output "links" {
  description = "The desired directed links derived from machine_links — one entry per direction — with the live link record (environment_id, status, expiry) once applied."
  value = {
    for k, e in local.edges : k => {
      link           = e.link
      direction      = e.direction
      source         = e.source
      target         = e.target
      url            = var.environments[e.target].url
      access         = e.access
      environment_id = t3_peer_link.edge[k].environment_id
      label          = t3_peer_link.edge[k].label
      status         = t3_peer_link.edge[k].status
      expires_at     = t3_peer_link.edge[k].expires_at
    }
  }
}