---
title: Playwright MCP keeps a small server and cold-starts Chromium after inactivity
author: Loic-roux-404
date: 2026-12-24
branch: main
cost: { minutes: 38, tokens: 604135 }
id: l-8238d044
scope: repo
status: active
src: agent
touches:
  - tf-modules-services/playwright-mcp/main.tf
  - tf-modules-services/playwright-mcp/variables.tf
  - tf-modules-services/playwright-mcp/outputs.tf
  - tf-root-apps/main.tf
  - tf-root-apps/variables.tf
  - skeleton/terragrunt/apps/contabo/env.hcl
  - skeleton/terragrunt/apps/local/env.hcl
  - tf-modules-services/playwright-mcp/playwright_mcp.tftest.hcl
  - tf-modules-services/litellm/main.tf
  - tf-modules-services/litellm/variables.tf
---

## Decided
- Keep the small Playwright MCP Node server running and cold-start only Chromium: the CLI runs with `--idle-timeout 60000`, closing the browser after 60 seconds without a completed tool call and relaunching it on the next call. This releases the large browser allocation without adding an autoscaling control plane to the single-node cluster.
- Add the cluster Playwright MCP server to node T3 Code as `userSettings.mcpServers.playwright.url = "http://127.0.0.1:8931/mcp"`. A separate user service runs `kubectl port-forward --address 127.0.0.1 service/playwright-mcp 8931:8931` with automatic restart; T3 starts after the tunnel.
- Bind only loopback because the MCP endpoint is unauthenticated. The tunnel reuses the node admin kubeconfig through sudo, as the existing gateway script does.

## Tried and ruled out
- Full pod scale-to-zero was not added: it needs an HTTP interceptor or session controller, and a new pod invalidates MCP session state.
- Local Docker idle/relaunch probes were inconclusive: the baseline without the idle flag also got `ECONNREFUSED 127.0.0.1:8931` although the container log said it was listening. Do not treat those probes as evidence for or against idle relaunch.
- Using the Service DNS name from the node: `getent`/curl timed out because cluster DNS is pod-only.
- Writing the port-forward address inline as `127.0.0.1:8931:8931`: kubectl answered `Service playwright-mcp does not have a named port 127.0.0.1`. The explicit `--address` flag is required.

## Watch out
- Upstream README and CLI reference disagree on whether CLI idle timeout shuts the whole session. Verify a tool call, a 60-second idle interval, and a second tool call on the deployed pod before claiming runtime cold-start behavior.
- The MCP endpoint is unauthenticated and runs Chromium without its sandbox; keep it ClusterIP-only and disable ServiceAccount token automount.

In the code:
- `tf-modules-services/playwright-mcp/main.tf`: Deployment arguments, ClusterIP Service and `automount_service_account_token = false`.
- `tf-modules-services/playwright-mcp/playwright_mcp.tftest.hcl`: mock plan checks the image digest, idle timeout, selector, ServiceAccount setting and cluster DNS output.
- This is declarative configuration: apply the Contabo network layer before the running T3 server receives the MCP server. T3 sessions pick it up on their next start.
- The corrected loopback tunnel was smoke-tested on the node; the deployed systemd user service and a T3 browser tool call remain unverified until the NixOS change is applied.

- `nixos/t3code.nix`: `systemd.user.services.playwright-mcp-tunnel`, T3 unit ordering and `programs.t3code.userSettings.mcpServers.playwright.url`.
- Validation: `nixfmt --check nixos/t3code.nix` and `nix eval` for `deploy-contabo` returned the URL and corrected ExecStart.
