output "webhook_url" {
  description = "Incoming webhook URL for the alerts channel — the Alertmanager discord receiver credential"
  value       = discord_webhook.alerts.url
  sensitive   = true
}

output "channel_id" {
  description = "Alerts text channel snowflake ID"
  value       = discord_text_channel.alerts.id
}