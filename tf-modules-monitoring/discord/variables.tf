variable "server_id" {
  description = "Discord server (guild) snowflake ID. The server must already exist: bot tokens cannot create servers. The bot needs Manage Channels + Manage Webhooks on it."
  type        = string
}

variable "channel_name" {
  description = "Text channel the alerts webhook posts to"
  type        = string
  default     = "alerts"
}

variable "webhook_name" {
  description = "Webhook display name. Discord rejects names containing \"clyde\" or \"discord\" (case-insensitive)."
  type        = string
  default     = "observability"

  validation {
    condition     = !strcontains(lower(var.webhook_name), "clyde") && !strcontains(lower(var.webhook_name), "discord")
    error_message = "webhook_name must not contain \"clyde\" or \"discord\": the Discord API rejects such names."
  }
}