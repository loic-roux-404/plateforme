# Plan-level proof of the Discord alert objects without a server: one text
# channel on the operator's server, one webhook on that channel, and the
# name rule Discord enforces on webhooks.
mock_provider "discord" {}

run "channel_and_webhook" {
  command = plan

  variables {
    server_id = "123456789012345678"
  }

  assert {
    condition     = discord_text_channel.alerts.server_id == "123456789012345678" && discord_text_channel.alerts.name == "alerts"
    error_message = "The alerts channel is created on the operator's server."
  }

  assert {
    condition     = discord_text_channel.alerts.sync_perms_with_category == false
    error_message = "Category permission sync stays off: the channel has no category and the provider errors on read otherwise."
  }

  assert {
    condition     = discord_webhook.alerts.name == "observability"
    error_message = "The webhook carries a Discord-valid name (no clyde/discord substring)."
  }
}

run "invalid_webhook_name_rejected" {
  command = plan

  variables {
    server_id    = "123456789012345678"
    webhook_name = "Discord Alerts"
  }

  expect_failures = [var.webhook_name]
}