# Apps layer

The apps layer (`terragrunt/apps/<env>`, module `tf-root-apps`) deploys the
business services with Helm. Enable exactly the apps you want in the unit's
`env.hcl`; everything else stays off. Apply the paas layer first — the apps
layer validates `enable_mesh` from its output and refuses to deploy admin UIs
with no NetBird gate.

## Catalog

| App | Flag | What it is | Admin UI (mesh-only) |
|---|---|---|---|
| n8n | `enable_n8n` | Workflow automation; webhooks/forms stay public with n8n's own auth | `n8n.mesh.<domain>` |
| Supabase | `enable_supabase` | Postgres backend-as-a-service; REST/Auth/Storage APIs stay public with keys/JWT | `supabase.mesh.<domain>` (Kong basic auth) |
| Windmill | `enable_windmill` | Code-first workflows, scripts and internal apps | `windmill.mesh.<domain>` |

`windmill_enable_extra` adds the windmill-extra pod (LSP, debugger) and the
public `windmill-ws.<domain>` websocket ingress — see
[5. NetBird admin access](5-mesh-access.md). Off by default to fit the local VM.

Other modules exist under `tf-modules-services/` (valkey, mongodb) but are
not wired into `tf-root-apps` yet. The postgres module is consumed
internally by supabase and windmill.

## Deploy

```bash
paas tg apps/local apply -auto-approve     # wrapper
make terragrunt/apps/local                 # in-repo integration test bed
```

After the apply, check in order: pods ready (`kubectl --context plateforme get
pods -n <namespace>`), helm release `deployed` (`helm --kube-context plateforme
list -n <namespace> -a`), ingress answers (`curl -sI https://<app>.<domain>/`),
then retrieve credentials (below).

### Local VM rules (one app at a time)

The local VM has ~6 GiB RAM and a 24 GiB disk:

- Enable **one** app per run; `destroy` it before testing the next.
- Check headroom first: `nix run github:loic-roux-404/plateforme#paas -- ssh local free -m` and `df -h /`. Under ~2 GiB
  free RAM or ~3 GiB free disk, prune: delete non-Running pods
  (`kubectl delete pods -A --field-selector=status.phase!=Running`), then on
  the node `crictl rmi --prune`
  (`--runtime-endpoint unix:///run/k3s/containerd/containerd.sock`), then
  `sudo fstrim -a`.
- Never grow the VM disk (`disk_size_gib` is capped at 24 GiB — the qcow2 lives
  on the host disk).
- After a failed helm install, delete the app namespace before retrying —
  stale PVCs and old PGDATA poison retries. After 2 identical failures, stop
  and read pod logs/events instead of retrying.

## Credentials and login

Generated credentials are Terraform outputs (never hardcoded):

```bash
paas tg apps/local output -json supabase_dashboard_username
paas tg apps/local output -json supabase_dashboard_password
paas tg apps/local output -json n8n_encryption_key   # needed to restore imported credentials
```

- **Supabase Studio**: Kong basic auth with the two outputs above.
- **n8n**: owner account created on first visit; credentials live in its database.
- **Windmill**: default superadmin `admin@windmill.dev` / `changeme` — replace
  it on first login.

### OpenBao credential view

OpenBao is the in-cluster credential authority for the paas and apps layers.
The server runs in the paas layer (`tf-modules-k8s/openbao`, Helm); the apps
layer's `openbao-config` module fills the credential view from layer outputs,
so a wiped volume is restored by re-applying the apps layer. SOPS remains the
bootstrap secret source (provider tokens, DNS, NetBird); service credentials
live in OpenBao KV entries.

- **Write-once entries**: `tf-modules-k8s/openbao-credentials` seeds existing
  values and generates new ones with OpenBao's own entropy
  (`sys/tools/random`), writes each entry once, then `ignore_changes` keeps
  Terraform out. A value rotated in the UI survives every later apply;
  consumers read the live entry through a data source, so rotation propagates
  on the next apply of the consuming layer. Adding a field to an existing
  entry needs a targeted replace of that entry (or a UI edit).
- **UI**: `https://openbao.mesh.<paas_base_domain>/` — NetBird `ops`/`ci`
  gate, GitHub login through Dex. The ops policy is read-only (values masked,
  copy button); writes need the bootstrap userpass admin.
- **Server off while entries are in state**: `state rm module.openbao_config[0]`
  first — the vault provider cannot authenticate to a server that no longer
  exists (see [5. Mesh access](5-mesh-access.md)).

### Metrics

n8n exposes `/metrics` on 5678 (`N8N_METRICS`,
`N8N_METRICS_INCLUDE_QUEUE_METRICS` in the module); the LiteLLM gateway serves
Prometheus metrics on a dedicated port 4001 (`prometheus` callback in the
shared gateway nix, `PROMETHEUS_METRICS_PORT` in the module). The LiteLLM
Service carries the `monitoring: "true"` label, n8n has an explicit scrape;
both are consumed by the paas-layer observability stack
([11. Monitoring](11-monitoring.md)). Windmill has no Prometheus endpoint on
Community Edition: its scripts push their own numbers.

### Windmill AI

The apps apply wires windmill's AI to the shared LiteLLM gateway when
`enable_litellm` is true: a create-or-update Job stores the gateway master
key as the secret variable `u/admin/litellm_master_key` and points the
`customai` resource (`u/admin/litellm`) at the in-cluster gateway Service.
The gateway owns the provider keys, the Zen session header and the
cross-provider failovers; the model ids (`kimi-k3.1-pro`,
`deepseek-v4.1-flash`) are served verbatim. No operator variable is needed.
With `enable_litellm` false the AI wiring is skipped entirely.
