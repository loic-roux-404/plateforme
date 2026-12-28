variable "proxy_token" {
  description = "BYOP proxy token plain_token from restful_operation.proxy_token (POST response; the operation never reads back, so the value persists in state)."
  type        = string
  sensitive   = true
}

variable "domain" {
  description = "NB_PROXY_DOMAIN: base domain of the account cluster. Built-in service domains are {sub}.{domain}; no CNAME verification."
  type        = string
}

variable "certificate_dns_names" {
  description = "SANs of the proxy TLS certificate (one multi-SAN cert in static mode). Must cover every admin service domain."
  type        = list(string)

  validation {
    condition     = length(var.certificate_dns_names) > 0
    error_message = "certificate_dns_names must list at least one admin service domain."
  }
}

variable "management_address" {
  description = "NetBird management gRPC address (Cloud default)"
  type        = string
  default     = "https://api.netbird.io:443"
}

variable "image" {
  description = "Reverse-proxy image. shortcut: latest tracks the beta; pin a digest once the migration is green."
  type        = string
  default     = "netbirdio/reverse-proxy:latest"
}

variable "issuer_name" {
  description = "cert-manager ClusterIssuer that issues the proxy certificate (pebble locally, Let's Encrypt in prod)"
  type        = string
  default     = "letsencrypt-acme-issuer"
}

variable "namespace" {
  description = "Namespace of the NetBird reverse-proxy pod."
  type        = string
  default     = "netbird"
}
