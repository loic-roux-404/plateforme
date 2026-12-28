
variable "contabo_instance" {
  description = "Contabo VPS instance ID (from `cntb get instances`). The module re-images this existing instance."
  type        = string
}

variable "object_storage_id" {
  description = "Contabo object storage subscription ID; its S3 endpoint is read from the Contabo API."
  type        = string
}

variable "object_storage" {
  description = "S3 credentials (access_key/secret_key) for the Contabo object storage, merged with the API's s3_url."
  type = object({
    access_key = string
    secret_key = string
  })
  sensitive = true
}

variable "contabo_credentials" {
  description = "Contabo API OAuth2 credentials (client id/secret plus customer user/password) for the contabo provider."
  type = object({
    oauth2_client_id     = string
    oauth2_client_secret = string
    oauth2_user          = string
    oauth2_pass          = string
  })
  sensitive = true
}

variable "image_version" {
  description = "NixOS image release tag; substituted into image_url_format and used as the uploaded image version."
  default     = "stable"
}

variable "image_url_format" {
  description = "printf-style URL template for the NixOS qcow2 release asset; %s is replaced by image_version."
  default     = "https://github.com/loic-roux-404/plateforme/releases/download/nixos-%s/nixos.qcow2"
}

variable "ssh_connection" {
  description = "SSH access to the re-imaged node: user plus public/private key paths."
  type = object({
    user        = string
    public_key  = string
    private_key = string
  })
  sensitive = true
  default = {
    private_key = "~/.ssh/id_ed25519"
    public_key  = "~/.ssh/id_ed25519.pub"
    user        = "admin"
  }
}

variable "node_hostname" {
  description = "OS hostname / display name set on the Contabo instance."
  type        = string
}
