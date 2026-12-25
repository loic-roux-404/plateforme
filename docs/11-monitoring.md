# Monitoring

Lightweight, read-only observability: **Headlamp** (cluster UI) on top of the
**metrics-server** resource metrics. No time-series database, no log
aggregation, no alerting — the smallest footprint that answers "what is
running, what does it consume, what did it log".

## What is monitored

| Surface | Source | Data | Retention |
|---|---|---|---|
| Workload metrics (every pod) | metrics-server (`metrics.k8s.io`) | current CPU + memory per pod/container | none (live values only) |
| Node metrics | metrics-server | current CPU + memory per node | none |
| Pod logs | Kubernetes API (`pods/log`) | live tail + previous container instance | whatever the node's container logs hold |
| Events | Kubernetes API | warning/error events per resource | cluster event TTL (~1 h) |
| Workload state | Kubernetes API | status, restarts, probes, YAML, resource map | live |

Every namespace is covered automatically — metrics-server scrapes all kubelets,
so a new service appears in Headlamp with no per-service wiring.

**Not monitored (yet):** metric history and trends, disk usage over time,
centralized log search, alerts. The `tf-modules-monitoring/` placeholders
(grafana, loki, victoria) are empty; a Prometheus/Loki stack is the upgrade
path when history or alerting is needed. App-level Prometheus exporters are
not wired in any service module — enabling them without a scraper gains
nothing.

## Access

| Service | URL | Gate |
|---|---|---|
| Headlamp | `https://headlamp.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` + read-only viewer token |

Join the mesh first (`make login ENV=contabo`), open the URL, paste the
viewer token:

```bash
paas tg paas/contabo output -json headlamp_viewer_token
# in-repo equivalent:
make -C secrets tg LAYER=paas/contabo ARGS='output -json headlamp_viewer_token'
```

The token is **read-only**: it is bound to the built-in `view` ClusterRole
(workloads, nodes, pods/log and metrics.k8s.io reads; no secrets, no writes).
Write buttons never appear. See [NetBird admin access](5-mesh-access.md) for
the mesh path.

## Module deployment (technical)

Module: `tf-modules-k8s/headlamp`, composed by `tf-root-paas` (paas layer).

- **Helm release** `headlamp` (chart `headlamp`, repo
  `https://kubernetes-sigs.github.io/headlamp/`, pinned by
  `var.chart_version`, default `0.47.0`). `atomic = true`,
  `take_ownership = true`, namespace `headlamp` created by the release.
- **One pod**, no database, no agents: requests 50m CPU / 64Mi, limits
  300m / 128Mi. The UI is static JS served by a small Go backend that proxies
  the Kubernetes API with the *user's* token — the pod itself holds no
  cluster permissions (`clusterRoleBinding.create = false`; the chart's
  optional binding would default to `cluster-admin`).
- **Login identity**: the chart's ServiceAccount `headlamp` plus a
  long-lived token Secret `headlamp-viewer-token`
  (`kubernetes.io/service-account-token`), bound cluster-wide to `view` by
  the `headlamp-view` ClusterRoleBinding. On RKE2 the aggregated `view` role
  already includes `metrics.k8s.io` pods/nodes reads — no custom role.
  Rotation: taint the secret (a new token is minted; the old one dies with
  the secret).
- **Admin path**: catalog entry `headlamp` in `tf-root-paas`
  (`local.cluster_admin_services`, `mesh_wide = false` → `ops`/`ci` groups)
  becomes a `restful_resource` NetBird-Only reverse-proxy service
  (`module.netbird`). The proxy dials `headlamp.headlamp.svc.cluster.local:80`
  directly (`direct_upstream`); the proxy certificate gains the
  `headlamp.mesh.<paas_base_domain>` SAN automatically from the catalog keys.
  No Ingress exists in the admin path; off-mesh the name does not resolve.
- **Metrics source**: metrics-server (bundled with RKE2; the
  `tf-modules-k8s/metrics-server` module exists for clusters without it).
  Headlamp shows a notice instead of charts when the metrics API is absent.

Apply and verify:

```bash
paas tg paas/contabo apply
kubectl --context plateforme get pods -n headlamp
helm --kube-context plateforme list -n headlamp
```

Upgrade: bump `chart_version` in the module (or pass it from the root) and
re-apply the paas layer. Gate tests: `tf-root-paas/paas.tftest.hcl` asserts
the service catalog count (6 admin surfaces, 7 with the T3 worker).
