variable "node_hostname" {
  description = "SSH host used to reach the node and fetch its kubeconfig."
  type        = string
}

variable "ssh_connection" {
  description = "SSH credentials used to read the kubeconfig off the node."
  type = object({
    user        = string
    public_key  = string
    private_key = string
  })
  default = {
    private_key = "~/.ssh/id_ed25519"
    public_key  = "~/.ssh/id_ed25519.pub"
    user        = "admin"
  }
  sensitive = true
}

variable "remote_k3s_config_location" {
  description = "Path of the kubeconfig on the node."
  default     = "/etc/rancher/rke2/rke2.yaml"
}

variable "context_cluster_name" {
  description = "Cluster name to select from the fetched kubeconfig (RKE2 writes 'default')."
  type        = string
  default     = "default"
}

variable "context_user_name" {
  description = "User name to select from the fetched kubeconfig (RKE2 writes 'default')."
  type        = string
  default     = "default"
}

variable "api_endpoint" {
  description = "Override for the apiserver endpoint output; empty falls back to node_hostname."
  type        = string
  default     = ""
}
