mock_provider "kubernetes" {}

run "cluster_internal_server" {
  command = plan

  assert {
    condition     = kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].container[0].image == "mcr.microsoft.com/playwright/mcp:latest@sha256:e2b408bd18452f9fcdbdda0d00c8377c430aaa6525cdc647e06557e4ec240fd3"
    error_message = "Playwright MCP image must remain pinned to the reviewed digest"
  }

  assert {
    condition     = kubernetes_service_v1.playwright_mcp.spec[0].selector.app == "playwright-mcp"
    error_message = "Service must select the Playwright MCP pods"
  }

  assert {
    condition     = element(kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].container[0].args, index(kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].container[0].args, "--idle-timeout") + 1) == "60000"
    error_message = "Chromium must close after 60 seconds without a completed tool call"
  }

  assert {
    condition     = strcontains(element(kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].container[0].args, index(kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].container[0].args, "--allowed-hosts") + 1), "127.0.0.1:8931")
    error_message = "Allowed hosts must include the node loopback tunnel address T3 dials (403 otherwise)"
  }

  assert {
    condition     = kubernetes_deployment_v1.playwright_mcp.spec[0].template[0].spec[0].automount_service_account_token == false
    error_message = "Playwright MCP must not receive Kubernetes API credentials"
  }

  assert {
    condition     = output.mcp_url == "http://playwright-mcp.default.svc.cluster.local:8931/mcp"
    error_message = "MCP endpoint must use the cluster-internal Service DNS name"
  }
}
