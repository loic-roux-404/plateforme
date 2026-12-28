variable "gandi_token" {
  description = "Gandi API personal access token (LiveDNS scope)."
  type        = string
}

variable "domain" {
  description = "DNS zone managed at Gandi (the paas base domain)."
  type        = string
}

variable "target_ip" {
  description = "Public IP the domain's A records point to (the node)."
  type        = string
  validation {
    condition     = var.target_ip != ""
    error_message = "Empty Ip address"
  }
}
