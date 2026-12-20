---
title: "NetBird reverse proxy lifecycle: token-first apply, vanishing peers, and the node setup key"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-273eb7ca
scope: repo
status: active
src: agent
touches:
  - tf-root-paas/main.tf
  - tf-root-network/main.tf
  - docs/5-mesh-access.md
---

## Decided

- The reverse-proxy token is a `restful_operation` (magodo/restful 0.26.0, `use_sensitive_output`), never a `restful_resource`; rotation = taint the operation.
- The node's NetBird setup key is a reusable, non-expiring `netbird_setup_key.node` in **tf-root-network** (the boot-time consumer; a paas-layer home would cycle network↔paas dependencies), gated by `enable_mesh`.
- A dead mesh proxy peer is fixed by deleting the proxy pod — services follow the account cluster, no Terraform change.

## Watch out

**First apply: token, then cluster, then services.** `plain_token` exists only in the POST response, and `restful_resource` always reads back after create/update (the list model has no `plain_token`, so the value is silently lost). The operation never reads back, so the token persists in state. `sensitive_output` is a dynamic type: attribute access fails while unknown, so a fresh state needs `-target=restful_operation.proxy_token` first, then the full apply. The account cluster only appears in `netbird_reverse_proxy_clusters` after the proxy pod connects; the data source `depends_on` the proxy module so a fresh state defers the read to apply time, and the service precondition fails loudly if the cluster is missing (check the pod: token, `NB_PROXY_DOMAIN`, management connection). Services are `restful_resource` (the netbird provider has no `private`/`access_groups` fields): dashboard edits are overwritten on the next apply, not merged. Operator peer membership is code-managed via `netbird_ops_peers` (NetBird Cloud has no GitHub IdP group sync). Prod: import a hand-made mesh zone/ops group instead of creating. Off-mesh `*.mesh` requests cannot resolve (private DNS) or get 403, never an admin page. Runbook: `docs/5-mesh-access.md`.

**Mesh peers vanish silently.** The proxy's embedded peer is ephemeral — a disconnect (node reboot, pod restart, overnight network reset) deletes it from the account, and the pod can sit `1/1 Running` with a dead management session ("retry silently" in logs, no re-registration). Fix: delete the proxy pod. The node's old SOPS-authored setup key expired the same way (`netbird-wt0-login` fails "setup key is invalid" at boot → `NeedsLogin` → kubectl over mesh dead while direct-IP kubectl still works). After a key rotation restart `netbird-wt0-login` (it only runs at boot). Re-login creates a NEW peer id/IP — the `kube.mesh` A record (`netbird_dns_record.kube`, paas layer) re-reads it on the next apply.

**Provider quirk**: `data.netbird_peers` returns `ids` only (its `ip` stays null, `hostname` filter matches nothing — filter by `name`); chain `data.netbird_peer` by id for the IP.

In the code: `tf-root-paas/main.tf` (proxy_token operation, services, dns record), `tf-root-network/main.tf` (node setup key), `tf-modules-k8s/netbird-proxy` (proxy pod), `docs/5-mesh-access.md`.