# The alert path's Discord objects: one text channel and one webhook on it.
# The provider (bot token) is configured at the root so this module stays
# count-capable. The webhook URL output is the credential Alertmanager posts
# with — sensitive, never print it.
resource "discord_text_channel" "alerts" {
  server_id = var.server_id
  name      = var.channel_name
  # The channel lives at the server root (no category). The provider defaults
  # this to true and its read/update then fails: "Can't sync permissions with
  # category ... doesn't have a category".
  sync_perms_with_category = false
}

resource "discord_webhook" "alerts" {
  channel_id = discord_text_channel.alerts.id
  name       = var.webhook_name
}