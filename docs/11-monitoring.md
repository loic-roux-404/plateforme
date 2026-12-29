# Monitoring

Metrics live in **VictoriaMetrics**, logs in **VictoriaLogs** (VictoriaMetrics
itself stores no logs). `vmagent` scrapes, `vlagent` collects, `vmalert`
evaluates rules and sends them to Alertmanager. No Prometheus server, no
Grafana, no Loki, no in-cluster web cluster UI: **Perses** is the single UI
for metrics and logs (dashboards with namespace/pod variable selects, LogsQL
search), and ad-hoc cluster inspection runs from VS Code over the kubectl path.

Everything is one module, `tf-modules-monitoring/victoria`, applied by the
paas layer: one `victoria-metrics-k8s-stack` release (operator, vmsingle,
vmagent, vmalert, Alertmanager, vlsingle, vlagent, node-exporter,
kube-state-metrics), a second `vmalert` for LogsQL rules (one vmalert
instance queries one datasource), and a `perses` release for the dashboards.

## What is collected

| Source | How it gets in | Where it is set |
|---|---|---|
| Node CPU, memory, disk, network | node-exporter (chart) | module |
| Pods, containers, deployments | kubelet/cAdvisor + kube-state-metrics (chart) | module |
| Pod logs | vlagent `k8sCollector` | module |
| kubelet and containerd logs | vlagent `fileCollector.glob` on `/var/lib/rancher/rke2/agent/logs/kubelet.log` and `.../containerd/containerd.log` (RKE2 keeps them in files, not journald) | module |
| rke2-server, kernel, SSH, NetBird, T3 | `systemd-journal-upload` to `http://10.43.0.250:9428/insert/journald` | `nixos/configuration.nix` |
| Longhorn | `VMServiceScrape` on the `manager` port | module |
| cert-manager, Dex | `VMServiceScrape` on `tcp-prometheus-servicemonitor` / `telemetry` | module |
| n8n | `N8N_METRICS=true`, `N8N_METRICS_INCLUDE_QUEUE_METRICS=true`; off by default, so no scrape ships — re-add a `VMServiceScrape` (targetPort 5678) when enabling it, or the empty pool raises `ScrapePoolHasNoTargets` | n8n module |
| LiteLLM | `prometheus` callback, dedicated port 4001 | gateway nix + litellm module |
| Ingress (rate, errors, latency) | `rke2-ingress-nginx-controller-metrics` Service | `paas.manifests."rke2-ingress-nginx-config.yaml"` |
| Windmill | no scrape (its Prometheus endpoint is Enterprise-only); scripts push their own numbers | your scripts |
| Your apps | Service label `monitoring: "true"` + a port named `metrics` | each app |

Retention is 14 days for both databases, on two 10 GiB Longhorn volumes.
VictoriaLogs has the fixed ClusterIP `10.43.0.250` (`logs_cluster_ip`): the
host's journald uploader cannot resolve cluster DNS. The upload unit retries
until VictoriaLogs answers, so the node can come up before the stack.

## UI (NetBird, ops group only)

| UI | URL | Gate |
|---|---|---|
| Metrics + logs (Perses) | `https://metrics.mesh.<paas_base_domain>/` | NetBird `ops` |

Perses has no login of its own, and anyone who reaches it can also write data
and delete series: that is why it is `ops`-only, narrower than the other
admin surfaces. The databases' built-in UIs (vmui, VictoriaLogs
`/select/vmui`) are not exposed — they answer only on their in-cluster
Services. See [NetBird admin access](5-mesh-access.md).

Dashboards are Perses resources in
`tf-modules-monitoring/victoria/provisioning/` (project `paas`, two
datasources proxying vmsingle and vlsingle, and the Node, Workloads, Platform
and Logs dashboards). The ConfigMap mounts at `/etc/perses/provisioning`;
Perses injects the files at startup and re-injects them every 10 minutes, so
UI edits to these four dashboards are reverted — change the JSON and apply
instead. Dashboards you create in the UI persist on a 1 Gi Longhorn volume.
The Workloads dashboard has `Namespace` and `Pod` multi-select variables (the
pod list follows the namespace selection); byte panels use Perses' `bytes`
unit, which scales to KB/MB/GB automatically. The Logs dashboard has the same
selects (from the vlagent stream fields `kubernetes.pod_namespace` /
`kubernetes.pod_name`), a free-text LogsQL search box, log-volume and panic
charts, and a logs table; journald entries have no kubernetes fields, so they
show with the selects on "All".

## Alerts

The chart's default Kubernetes and node rules (synced by the chart's sync-job)
plus, in the module: unhealthy Longhorn volume, certificate expiring within 14
days, kernel OOM kill, and `panic:` in pod logs (LogsQL, second vmalert).

**Severity policy: only `critical` pages Discord.** Everything else
(`warning`, `info`, and the label-less `Watchdog`/`InfoInhibitor`) falls
through to the `blackhole` receiver and stays visible in the Alertmanager /
Perses UI only. The chart labels transient churn (pod restarts, rollout
mismatches, scrape gaps) `warning`; those used to spam the channel on every
apply. The module's own rules follow the same scheme: unhealthy Longhorn
volume and broken certificate renewal are `critical` (data at risk on the
single node; public TLS dies if renewal stays broken), kernel OOM kill and
pod-log `panic:` stay `warning`.

Alert Source links follow the operator route to the UI: with the mesh on,
both vmalerts set `external.url` to `https://metrics.mesh.<paas_base_domain>`
and `external.alert.source` to a deep-link into the Perses explore page (project `paas`,
the alert's expression preloaded — Prometheus explorer for metrics rules,
Log Explorer for LogsQL). Without the mesh the default in-cluster pod link
is kept.

Alertmanager posts critical alerts to Discord when
`monitoring_discord_webhook_url` is set; without it, everything goes to the
`blackhole` receiver. The URL itself is the
credential (anyone holding it can post to the channel): keep it in the SOPS
env YAML, never in plaintext config or outputs. The key flows into the paas
unit by variable-name match through the `secret_vars` merge in `env.hcl`:

```yaml
# wrapper <env>.yaml (SOPS-encrypted)
monitoring_discord_webhook_url: https://discord.com/api/webhooks/<id>/<token>
```

Two ways to get the webhook URL:

1. **Terraform-provisioned (preferred).** The paas layer's
   `tf-modules-monitoring/discord` module creates the `#alerts` text channel
   and its webhook in an existing Discord server, and feeds the URL straight
   into Alertmanager. One-time operator setup:
   - Create the server (bot tokens cannot create servers). Enable Developer
     Mode (User Settings → Advanced), right-click the server → Copy Server ID.
   - [Discord Developer Portal](https://discord.com/developers/applications)
     → New Application → Bot → Reset Token → copy the bot token (raw, no
     `Bot ` prefix).
   - Invite the bot to the server. The `permissions` integer in the invite
     link is what lands on the bot's managed role — a link without it (or
     with the wrong bits) leaves the bot unable to create channels, and the
     paas apply fails with `HTTP 403 Forbidden, "Missing Permissions", code
     50013`. The minimum is Manage Channels + Manage Webhooks (`536870928`);
     this platform's bot (`observability`) was invited with Administrator
     (`8`) instead, which also works but gives a leaked token full control
     of the server. The application's **Installation** page
     (`https://discord.com/developers/applications/<application_id>/installation`)
     shows the install link; the direct OAuth2 URL is:

     ```
     https://discord.com/oauth2/authorize?client_id=<application_id>&scope=bot&permissions=8
     ```

     `<application_id>` is on the application's General Information page.
     Open the URL, pick the target server, authorize. Re-inviting the same
     bot with corrected permissions updates its role — no need to kick it
     first. Granting permissions to a same-named manual role does NOT work:
     only the bot's managed role (the one created at invite, tagged with the
     bot id) counts.
   - Put `discord_bot_token` and `discord_server_id` in the SOPS env YAML
     (both flow into the paas unit by variable-name match; never hardcode
     `discord_server_id = ""` in env.hcl — the explicit merge map would
     clobber the YAML value).

   The next paas apply provisions everything. Rotate with
   `-replace=module.discord.discord_webhook.alerts`; destroying the module
   deletes the channel and webhook.
2. **Manual fallback.** Create the webhook in Discord (channel settings →
   Integrations → Webhooks → New Webhook → copy URL) and set the SOPS key
   above. Used only when the provisioning inputs are absent.

The receiver uses Alertmanager's native `discord_configs` (default templates:
red embed when firing, green when resolved, `send_resolved = true`). The
Alertmanager image is pinned to v0.35.1 in the module — `discord_configs`
needs >= 0.27, and an older image rejects the config at startup. Grouping
(`group_wait 30s`, `group_interval 5m`, `repeat_interval 12h`) keeps posting
well under Discord's webhook rate limits; message content is capped at 2000
characters by Discord. `Watchdog` (the always-firing dead-man's switch) is
muted by a child route to `blackhole` — Discord only carries actionable
alerts.

The node needs outbound HTTPS to `discord.com` for Alertmanager's posts, and
the machine running Terraform (CI runner or desktop) needs it for the
provider's API calls. Nothing from the apps layer is involved: alerts work
right after the paas apply.

With one node, a node failure also takes down the alerting: keep an external
uptime check on the public hosts.

## Instrumenting your own code

**Long-running app:** expose `/metrics` with a Prometheus client library, then
label the Service and name the port:

```hcl
metadata {
  labels = { monitoring = "true" }
}
spec {
  port {
    name = "metrics"
    port = 9000
  }
}
```

**Windmill script or batch job:** push at the end of the run:

```python
import requests

requests.post(
    "http://vmsingle-vm.monitoring.svc:8428/api/v1/import/prometheus",
    data='valuation_rows_total{exchange="SIX"} 42\n',
    timeout=5,
)
```

**Logs:** write one JSON object per line to stdout with `msg`, `level` and your
own fields; vlagent parses JSON automatically. No log library or sidecar.

**OpenTelemetry:** metrics to `:8428/opentelemetry/v1/metrics`, logs to
`:9428/insert/opentelemetry/v1/logs`.

**A chart that ships a `ServiceMonitor`:** the VictoriaMetrics operator
converts prometheus-operator objects by default, so installing the Prometheus
CRDs is enough; otherwise write the matching `VMServiceScrape` in the module.

## Checks after apply

```bash
kubectl --context plateforme -n monitoring get pods          # all Running
kubectl --context plateforme -n monitoring port-forward svc/vmagent-vm 8429
# open http://127.0.0.1:8429/targets: every target up?
```

- Logs UI: `source:kubelet`, `kubernetes.pod_namespace:"n8n"`,
  `_SYSTEMD_UNIT:"rke2-server.service"` (host journal).
- Metrics UI: Dashboards tab, Node / Workloads / Platform.
- If node-exporter is down, allow TCP 9100 from the pod network in the node
  firewall.
- Longhorn's own `longhorn-manager` NetworkPolicy admits only Longhorn pods:
  the module adds `allow-vmagent-metrics` (TCP 9500 from vmagent) so the
  Longhorn scrape is not dropped.
- RKE2 embeds scheduler/controller-manager (loopback only) and etcd (own CA),
  so the chart's scrapes for those three are disabled.
- LiteLLM: the callback ships in the nix-built image. If the apps apply ran
  before `litellm-image.yml` published it, restart the pod:
  `kubectl -n litellm rollout restart deploy/litellm`.

## Ad-hoc cluster inspection (VS Code)

Workloads, logs, events and live resource usage without the stack: the
Kubernetes extension (`ms-kubernetes-tools.vscode-kubernetes-tools`) and the
read-only `kubernetes` MCP server, both in `.vscode/`. Connect with the task
**"kube: login (contabo)"** (or local), which runs `make login` (NetBird join +
Dex OIDC). Permissions are the Dex user's own RBAC.

```bash
make login ENV=contabo                      # or: make login (local)
kubectl --context plateforme top pods -A
kubectl --context plateforme logs -n <namespace> <pod> --tail=50
kubectl --context plateforme get events -A --sort-by=.lastTimestamp
```

metrics-server (bundled with RKE2) backs `kubectl top`; it keeps no history,
which is what VictoriaMetrics adds.

## Local environment

The local libvirt VM has ~6 GiB RAM. The stack's memory limits add up to about
3.3 GiB (requests ~1 GiB) on top of Longhorn, Dex and the rest of the paas
layer: check `ssh admin@<node_ip> free -m` before applying, and test apps one
at a time as usual. The two log-side components need the most headroom on a
first start: vlagent reads every log file from the beginning (512Mi limit;
128Mi OOMKilled it), and VictoriaLogs absorbs that replay (1Gi limit; 512Mi
OOMKilled it five times). Steady state on prod: vlagent ~165Mi, VictoriaLogs
~390Mi, VictoriaMetrics ~280Mi.
