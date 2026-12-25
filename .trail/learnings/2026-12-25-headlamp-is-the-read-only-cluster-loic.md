---
title: "Headlamp is the read-only cluster UI: one helm release, view-token login, mesh-fronted"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 13, tokens: 25960 }
id: l-8a3fde74
scope: repo
status: active
src: agent
touches:
  - ".agent/scratchpad.md"
  - tf-root-paas/main.tf
  - tf-root-paas/paas.tftest.hcl
  - docs/5-mesh-access.md
  - AGENTS.md
---

## Decided
- Headlamp (chart 0.47.0, ghcr image) is the cluster UI for workload/node CPU+memory and pod logs: one pod (50m/64Mi request, 300m/128Mi limit), no database, no agents. Module tf-modules-k8s/headlamp, paas layer, catalog entry headlamp (ops_ci gate) in tf-root-paas.
- Login is a long-lived read-only ServiceAccount token (kubernetes_secret_v1 headlamp-viewer-token) bound to the built-in `view` ClusterRole; root output headlamp_viewer_token. No OIDC: Dex tokens for a headlamp client would not pass the apiserver's OIDC client-id check without structured-authn changes.
- The chart's optional clusterRoleBinding defaults to cluster-admin — set create=false explicitly.

## Tried and ruled out
- A custom metrics.k8s.io ClusterRole: redundant. On RKE2 the aggregated `view` ClusterRole already includes metrics.k8s.io pods/nodes get/list/watch (verified live with kubectl get clusterrole view -o yaml). Binding `view` alone is enough.
- kubernetes_cluster_role_binding (non-_v1): provider deprecation warning; use _v1 like the secret resources.

## Watch out
- Prod apply of this change was blocked by the auto-mode classifier (prod + RBAC not named in the user's ask); plan was 4 add / 1 change (proxy cert SAN headlamp.mesh.<domain>) / 0 destroy. Operator must approve the prod apply explicitly.
- Root gate tests assert the service count: paas.tftest.hcl now expects 6 services (7 with t3). Adding a catalog entry means updating both counts.
- App-level Prometheus exporters are wired nowhere in tf-modules-services; Headlamp shows resource metrics only (no history, no log aggregation). Enabling exporters without a scraper is pointless.

In the code: tf-modules-k8s/headlamp/{main,variables,outputs}.tf; tf-root-paas/main.tf (catalog + module + output); tf-root-paas/paas.tftest.hcl (counts); docs/5-mesh-access.md (tables + token retrieval); AGENTS.md (six services).
