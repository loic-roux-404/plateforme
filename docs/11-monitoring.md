# Monitoring

Cluster observability runs from **VS Code**, over the same kubectl path as
the terminal — no in-cluster web UI (Headlamp was removed), no time-series
database, no log aggregation, no alerting. The smallest footprint that
answers "what is running, what does it consume, what did it log".

## What is monitored

| Surface | Source | Data | Retention |
|---|---|---|---|
| Workload metrics (every pod) | metrics-server (`metrics.k8s.io`) | current CPU + memory per pod/container (`kubectl top pods`) | none (live values only) |
| Node metrics | metrics-server | current CPU + memory per node (`kubectl top nodes`) | none |
| Pod logs | Kubernetes API (`pods/log`) | live tail + previous container instance | whatever the node's container logs hold |
| Events | Kubernetes API | warning/error events per resource | cluster event TTL (~1 h) |
| Workload state | Kubernetes API | status, restarts, probes, YAML, resource tree | live |

Every namespace is covered automatically — metrics-server scrapes all
kubelets, and the Kubernetes API needs no per-service wiring.

**Not monitored (yet):** metric history and trends, disk usage over time,
centralized log search, alerts. The `tf-modules-monitoring/` placeholders
(grafana, loki, victoria) are empty; a Prometheus/Loki stack is the upgrade
path when history or alerting is needed. App-level Prometheus exporters are
not wired in any service module — enabling them without a scraper gains
nothing.

## VS Code setup (automatic)

Two pieces, both configured in the repo's `.vscode/` directory:

- **Kubernetes extension** (`ms-kubernetes-tools.vscode-kubernetes-tools`,
  recommended in `.vscode/extensions.json` — VS Code offers to install it on
  first open). Cluster tree, pod logs, events, describe, YAML view/edit,
  port-forward. It reads the default kubeconfig (`$KUBECONFIG` or
  `~/.kube/config`), so the `plateforme` context written by `make login`
  appears with no extension configuration.
- **`kubernetes` MCP server** (`.vscode/mcp.json`,
  `kubernetes-mcp-server --read-only`): read-only cluster inspection for AI
  agents (pods, services, ingress, logs). Same kubeconfig discovery — no
  path pinned, no token.

Connect once per session with the VS Code task
**"kube: login (contabo)"** (or **"kube: login (local)"**):
Terminal → Run Task. The task runs `make login`, which joins NetBird when
the machine is not a connected peer (`sudo netbird up`, browser SSO) and
activates the `plateforme` context (Dex OIDC exec plugin — `kubectl` and
`kubelogin-oidc` are home-manager packages). Both the extension and the MCP
server pick the context up automatically; refresh the cluster tree after
the first login.

No login token to paste and no mesh URL: access rides the kubectl path
(`kube.mesh.<paas_base_domain>:6443`, NetBird peer + Dex OIDC). Permissions
are the Dex user's own RBAC (ops team → `cluster-admin`), not a shared
static token. See [NetBird admin access](5-mesh-access.md) for the mesh and
[7. CI access](7-ci-access.md) for CI.

Terminal equivalents:

```bash
make login ENV=contabo                      # or: make login (local)
kubectl --context plateforme top pods -A
kubectl --context plateforme logs -n <namespace> <pod> --tail=50
kubectl --context plateforme get events -A --sort-by=.lastTimestamp
```

## Metrics source

metrics-server is bundled with RKE2; the `tf-modules-k8s/metrics-server`
module exists for clusters without it. When the metrics API is absent,
`kubectl top` returns an error instead of values — everything else
(logs, events, state) keeps working.