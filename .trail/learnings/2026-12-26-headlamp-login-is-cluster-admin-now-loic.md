---
title: "Headlamp login is cluster-admin now, operator choice; view role hid cluster-scoped pages"
author: Loic-roux-404
date: 2026-12-26
branch: main
cost: { minutes: 3, tokens: 59377 }
id: l-d5d79f5f
scope: repo
status: active
src: agent
touches:
  - tf-modules-k8s/headlamp/main.tf
  - tf-modules-k8s/headlamp/outputs.tf
  - tf-root-paas/main.tf
  - docs/5-mesh-access.md
  - AGENTS.md
---

## Decided
- Operator chose full cluster-admin for the Headlamp login SA (2026-12-26), reversing the read-only `view` design from l-8a3fde74. Reason: `view` excludes cluster-scoped storage (persistentvolumes, storageclasses, volumeattributesclasses, ingressclasses), RBAC bindings, and CRDs (jobsets, gateway API) — the UI showed forbidden errors on those pages.
- Binding stays terraform-managed (chart clusterRoleBinding.create=false); resource renamed view -> admin, ClusterRoleBinding headlamp-view -> headlamp-cluster-admin (apply destroys the old binding, creates the new one).
- Output names kept (`viewer_token` / `headlamp_viewer_token`) to avoid rippling through tf-root-paas and docs; descriptions now say cluster-admin.

## Watch out
- The login token is now full cluster read/write. The NetBird ops/ci reverse-proxy gate is the only access control in front of it; treat the token like a cluster-admin credential.
- Supersedes only the RBAC part of l-8a3fde74; chart version, mesh fronting, token-secret mechanism from that learning still hold.

In the code: tf-modules-k8s/headlamp/main.tf (binding + comments), outputs.tf; tf-root-paas/main.tf (descriptions); docs/5-mesh-access.md; AGENTS.md.
