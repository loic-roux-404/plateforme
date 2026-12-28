variable "manage_policy" {
  description = "Own the terraform-admin policy. True in the layer that owns the server (paas); false elsewhere, so two states never fight over one policy."
  type        = bool
  default     = true
}

variable "mount" {
  description = "KV v2 mount holding one entry per service"
  type        = string
  default     = "platform"
}

variable "seed" {
  description = "Values that already exist (legacy random_password results), imported once so nothing rotates. service -> field -> value."
  type        = map(map(string))
  sensitive   = true
  default     = {}
}

variable "generate" {
  description = "NEW credentials OpenBao must generate: service -> field -> random bytes (hex output is twice as many characters). Fields already in the store are left alone."
  type        = map(map(number))
  default     = {}
}
