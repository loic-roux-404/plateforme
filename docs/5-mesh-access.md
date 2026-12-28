# NetBird admin access

Admin UIs (n8n editor, Supabase Studio, Windmill, Longhorn) and the LiteLLM gateway are reachable
**only through the NetBird mesh**, with TLS and friendly hostnames.
Longhorn and n8n additionally require peers in the `ops`/`ci` groups;
**Windmill, Supabase and LiteLLM accept any connected mesh peer** (built-in
`All` group). The app's own login or LiteLLM's master key remains the
account gate. The observability UIs (vmui, VictoriaLogs) are narrower still:
`ops` only, because they have no login of their own and accept writes and
deletes. Public apps keep their own auth on the public ingress; kubectl
keeps the `wt0` + Dex path; SSH is gated separately (see
[6. Nix options](6-nix-options.md)); CI access has its own page
([7. CI access](7-ci-access.md)).

## URLs

Mesh hostnames resolve **only while your machine is a connected NetBird
peer** (the zone distributes to the built-in `All` group) — NetBird serves
them through private DNS. Resolution is not access: each service still
checks its own access groups. Off the mesh the names do not resolve to the proxy, and the
public ingress returns 404 for them: there is no admin Ingress at all.

### Testing (local libvirt environment)

| Service | URL | Gate |
|---|---|---|
| Windmill | `https://windmill.mesh.kube.test/` | any NetBird peer (`All`) |
| Longhorn UI | `https://longhorn.mesh.kube.test/` | NetBird `ops`/`ci` |
| n8n editor | `https://n8n.mesh.kube.test/` | NetBird `ops`/`ci` |
| Supabase Studio | `https://supabase.mesh.kube.test/` | any NetBird peer (`All`) + Kong basic auth |
| LiteLLM gateway | `https://litellm.mesh.kube.test/` | any NetBird peer (`All`) + master key |
| OpenBao (credentials) | `https://openbao.mesh.kube.test/ui/` | NetBird `ops`/`ci` + Dex OIDC (ops team), read-only |
| Metrics + dashboards (vmui) | `https://metrics.mesh.kube.test/vmui` | NetBird `ops` only |
| Logs (VictoriaLogs) | `https://logs.mesh.kube.test/select/vmui` | NetBird `ops` only |
| n8n webhooks/forms | `https://n8n.kube.test/webhook…`, `/form…` | public, n8n's own auth |
| Supabase API | `https://supabase.kube.test/auth/v1…`, `/rest/v1…` | public, API keys/JWT |
| Dex (kube login) | `https://dex.kube.test` | public OIDC |
| Kubernetes API | `https://kube.mesh.kube.test:6443` | NetBird peer + Dex OIDC |

Local TLS is issued by the host's pebble CA; its root is imported into the
macOS keychain at activation. If pebble's CA rotates, re-import the root
(`curl -sk https://192.168.2.1:15000/roots/0`) or browsers/curl will not
trust the mesh certificates.

### Production (Contabo)

Same scheme with your Gandi domain (`paas_base_domain`, e.g.
`kube.example.com`):

| Service | URL | Gate |
|---|---|---|
| Windmill | `https://windmill.mesh.<paas_base_domain>/` | any NetBird peer (`All`) |
| Longhorn UI | `https://longhorn.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` |
| n8n editor | `https://n8n.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` |
| Supabase Studio | `https://supabase.mesh.<paas_base_domain>/` | any NetBird peer (`All`) + Kong basic auth |
| LiteLLM gateway | `https://litellm.mesh.<paas_base_domain>/` | any NetBird peer (`All`) + master key |
| OpenBao (credentials) | `https://openbao.mesh.<paas_base_domain>/ui/` | NetBird `ops`/`ci` + Dex OIDC (ops team), read-only |
| Metrics + dashboards (vmui) | `https://metrics.mesh.<paas_base_domain>/vmui` | NetBird `ops` only |
| Logs (VictoriaLogs) | `https://logs.mesh.<paas_base_domain>/select/vmui` | NetBird `ops` only |
| T3 Code worker (node) | `https://t3.mesh.<paas_base_domain>/` | any NetBird peer (`All`) by default + t3 pairing (`enable_t3_worker`, `t3_mesh_wide`) |
| T3 Code worker (desktop) | `https://mac.mesh.<paas_base_domain>/` | NetBird `ops` only (`enable_t3_desktop`, `t3_desktop_peer`); peer target |
| n8n webhooks/forms | `https://n8n.<paas_base_domain>/webhook…` | public, n8n's own auth |
| Supabase API | `https://supabase.<paas_base_domain>/auth/v1…` | public, API keys/JWT |
| Dex (kube login) | `https://dex.<paas_base_domain>` | public OIDC |
| Kubernetes API | `https://kube.mesh.<paas_base_domain>:6443` | NetBird peer + Dex OIDC |

Join the mesh first: `make login` (or `make login ENV=contabo`) starts
`sudo netbird up` when the machine is not a connected peer, then prints
the Dex kubeconfig setup. Operator devices are managed into the `ops`
group by Terraform (`netbird_ops_peer_names`, resolved to peer ids at plan
time; `netbird_ops_peers` for explicit ids); CI runners join `ci` with the
ephemeral setup key.

## Architecture

There is **no ingress controller and no operator routing peer in the
admin path**. A BYOP (bring-your-own-proxy) NetBird reverse-proxy pod runs
in the cluster, joins the mesh as its own peer, and terminates TLS for
the mesh hostnames. NetBird-Only Access checks the caller's peer group
before any request reaches a backend; the proxy then dials the admin
ClusterIP Service directly over cluster DNS (`direct_upstream`).

```mermaid
flowchart LR
    subgraph clients [Clients]
        mac["Operator Mac<br/>(ops peer)"]
        ci["CI runner<br/>(ci peer)"]
        off["Off-mesh caller"]
    end

    subgraph cloud [NetBird Cloud]
        mgmt["Management + private DNS<br/>mesh.&lt;domain&gt; zone"]
    end

    subgraph node [Single-node RKE2 cluster]
        proxy["netbird-proxy pod<br/>BYOP, embedded peer<br/>TLS: cert-manager multi-SAN cert"]
        svc["Admin ClusterIP Services<br/>windmill-app:8000 / longhorn-frontend<br/>n8n:5678 / supabase-kong:8000"]
        pub["Public ingress-nginx<br/>dex + n8n webhooks + Supabase API"]
        api["kube-apiserver :6443"]
        wt0["Node wt0 peer"]
    end

    mac -- "WireGuard<br/>https://app.mesh.&lt;domain&gt;" --> proxy
    ci -- "WireGuard<br/>https://app.mesh.&lt;domain&gt;" --> proxy
    mgmt -- "group membership + private DNS" --> proxy
    proxy -- "direct_upstream<br/>cluster DNS, HTTP" --> svc
    off -- "https://app.mesh.&lt;domain&gt;<br/>404 / no resolution" --> pub
    mac -- "public paths" --> pub
    mac -- "kubectl via wt0 + Dex" --> wt0
    wt0 --> api
```

Request path for an admin UI:

```mermaid
sequenceDiagram
    participant P as Operator peer (ops)
    participant D as NetBird private DNS
    participant X as netbird-proxy pod
    participant S as Admin ClusterIP Service

    P->>D: resolve windmill.mesh.<domain>
    D-->>P: proxy mesh IP (100.94.x.x)
    P->>X: HTTPS over WireGuard (peer identity)
    X->>X: map source to peer, check service access groups
    alt peer in access groups (windmill/supabase: All)
        X->>S: HTTP direct_upstream (cluster DNS)
        S-->>X: response
        X-->>P: 200/302 + identity headers upstream
    else peer outside groups
        X-->>P: 403
    end
```

### Components

- **BYOP proxy pod** (`tf-modules-k8s/netbird-proxy`, nested in the
  `tf-modules-k8s/netbird` module, paas layer):
  `netbirdio/reverse-proxy` in embedded mode (`NB_PROXY_PRIVATE=true`).
  NetBird Cloud's shared proxy clusters do not advertise the `Private`
  capability; an account cluster with an embedded peer does. The proxy
  token is created by Terraform
  (`module.netbird.restful_operation.proxy_token`) from the management
  PAT.
- **NetBird-Only Access**: the proxy resolves the caller back to a NetBird
  peer through its WireGuard tunnel and checks the service's access
  groups (`ops`, `ci`; windmill and supabase use the built-in `All` group,
  so any connected peer passes). No login page, no source-IP guess. Peers
  outside the groups get 403; off-mesh callers cannot reach the proxy at all.
  Identity headers (`X-NetBird-User`, `X-NetBird-Groups`) are stamped on
  upstream requests; the management API auto-generates the ACL policy
  from the access groups.
- **Direct upstream targets**: private services target the proxy cluster
  itself (`target_type: cluster`, `options.direct_upstream: true`). The
  in-cluster proxy dials `longhorn-frontend.longhorn-system`,
  `windmill-app.windmill:8000`, `n8n.n8n:5678`,
  `supabase-supabase-kong.supabase:8000` over cluster DNS. WebSocket and
  SSE are supported on HTTP services.
- **Domains and TLS**: built-in account-cluster domains
  `{sub}.{NB_PROXY_DOMAIN}` with `NB_PROXY_DOMAIN=mesh.<paas_base_domain>`
  — no CNAME verification, no public DNS. One multi-SAN cert-manager
  `Certificate` (all admin hosts) feeds the proxy in static cert
  mode; cert-manager's http-01 solver creates transient public challenge
  Ingresses per SAN, so issuance works without any admin public ingress.
  Rotation hot-reloads. The mesh DNS zone and the `ops` group are
  Terraform-managed in `tf-modules-k8s/netbird` (called by `tf-root-paas`);
  the `kube.mesh.<domain>` A record (kubectl path) is too —
  `netbird_dns_record.kube`, content looked up from the node peer by name
  (`node_hostname`, default `nixos`).
- **Windmill websockets**: the proxy dials `windmill-app:8000` only, so the
  editor's LSP (`/ws/`) and debugger (`/ws_debug/`) sockets take a separate
  public ingress `windmill-ws.<paas_base_domain>` (apps layer,
  `windmill_enable_extra`). It is rate-limited (5 rps, 10 connections per IP)
  and windmill's gateway still requires signed tokens on every route except
  ping/health. The apps layer sets the instance setting `ws_base_url` to
  `wss://windmill-ws.<paas_base_domain>` automatically (windmill module, via a
  generated `SUPERADMIN_SECRET`), so the mesh UI uses it after a reload.
  Multiplayer (`/ws_mp/`) needs Enterprise Edition.
- **Terraform layout**: the services are `restful_resource` objects
  (magodo/restful) against the management API — the `netbirdio/netbird`
  provider has no `private`/`access_groups` fields. Zone, ops group, CI
  setup key, proxy token operation and the proxy pod live in
  `tf-modules-k8s/netbird` (the admin-service catalog stays in
  `tf-root-paas`); the network layer keeps only the node deploy, `wt0`
  peer and SSH gate.
- **Node-hosted upstreams**: a service without a cluster Service (the T3
  Code worker, `nixos/t3code.nix`, `enable_t3_worker`) is the same
  `restful_resource` with a direct-upstream target on the node's `flannel.1`
  address (`node_pod_ip`). The worker binds that address only: pods reach it
  (Calico accepts workload-to-host), mesh peers have no route to it, so the
  proxy's group gate is the only door. It is **mesh-wide (`All`) by default**
  (`t3_mesh_wide = true`) so every peer can share claude sessions; set
  `t3_mesh_wide = false` to narrow it back to `ops`. It runs code as the node's
  admin user, so NetBird identity is the only gate — treat mesh membership as
  full trust. `node.mesh.<domain>` is the node's generic mesh name
  (`netbird_dns_record.node`), next to `kube.mesh`. The `/pairing/` path on that
  host is a second target on the same service for the one-time-token mint page.

T3 project registration, phone pairing, desktop environment links and the
shared Claude/LiteLLM stack are documented in
[9. AI environment](9-ai-environment.md).

## T3 workers: Mac ↔ node, all-peer session sharing

Both the Mac and the node run a **headless, CLI-only** T3 server (the desktop
app is stripped; `serve` opens no browser). The operator drives them from the
node UI (`t3.mesh`) or a paired phone, not a local Mac UI.

- **Mac worker** (`nixos-darwin/t3code.nix`): `t3 serve` binds `0.0.0.0`. It must
  not bind only the NetBird IP: NetBird routes the Mac's *own* mesh IP through
  the tunnel, so a mesh-IP bind is unreachable from the Mac itself and the local
  `t3` CLI (which reads `server-runtime.json`) cannot reach its own server.
  Loopback serves the CLI, the mesh IP serves peers. Caveat: with the macOS
  firewall off this also listens on the LAN. Claude on the Mac uses the local
  litellm gateway via `~/.claude/settings.json` (rtk-proxy).
- **Node worker** (`nixos/t3code.nix`): binds `flannel.1`, fronted by the
  mesh-wide proxy. Claude uses `litellm.mesh.<domain>` from the unit env.
- **Mac HTTPS front** (`enable_t3_desktop`, `t3_desktop_peer` in `tf-root-paas`):
  `mac.mesh.<domain>`, **ops-only**. The Mac is a machine running the NetBird
  client, so its service uses a **peer target**, routed through the proxy's
  embedded NetBird client. The `cluster` + `direct_upstream` target every other
  service uses dials the proxy's *own host network stack* and has no route into
  the mesh, so it cannot serve a mesh peer. No access policy is needed towards
  the target: a service reaches it through the proxy's own tunnel. The peer is
  resolved by machine name at plan time, so a changed mesh IP does not matter.
  The **node must be in the ops group** (`netbird_ops_peer_names`) to use it: an
  ops-only service publishes its mesh DNS record and proxy access to its access
  groups only, so from a peer outside them `mac.mesh` resolves to the public
  ingress and the proxy answers 403.
- **Provider models as code**: both declare
  `providerInstances.claudeAgent = { driver, enabled, config.customModels }`
  (ids shared from `nixpkgs/claude-code-settings.nix`). `driver` and `enabled`
  are required: with `config` alone t3's strict parser rejects the whole
  `settings.json` ("Missing key …claudeAgent.driver") and silently uses defaults.
  This adds the litellm ids; hiding the bundled Anthropic catalog is separate
  runtime state (`providerModelPreferences.claudeAgent.hiddenModels`), not nix.
- **Links are paired by hand, both directions**, with `--access full-access`:
  `t3 pair` on the target, then `t3 environment link <url> --pairing-code <code>
  --access full-access` on the source. Mac→node uses `https://t3.mesh.<domain>`;
  node→Mac uses `https://mac.mesh.<domain>` — t3 refuses plain-http links
  off-loopback, which is why the Mac needs the HTTPS front. No codes are stored
  in SOPS or nix, and they expire in minutes. The declarative path
  (`tf-modules-nix/t3-environments` + `terraform-provider-t3`, inbound
  allowlist `inbound_ceilings`) reconciles both directions from one config
  entry over the orchestration API — see
  [9. AI environment](9-ai-environment.md#declarative-topology-terraform--nix).
- **No reconnect daemon.** `t3 environment link` needs a fresh pairing code and
  t3 has no reconnect command, so a periodic re-link cannot work; t3 keeps the
  links itself (they carry their own credential and expiry) and tracks
  reachability per link. Re-pair by hand if `t3 environment list` shows a link
  `unreachable`, `expired` or missing — or apply the t3-environments module
  (`force_relink = true`), which re-mints and re-links on demand, not on a timer.

## What each service is

| Service | What it does | Signing in |
|---|---|---|
| **Windmill** | Code-first workflows, scripts and internal apps over your databases and APIs. | "GitHub" button: SSO through Dex (GitHub org, ops/apps teams), user created at first login and auto-added to the `apps` workspace as developer (the `admins` workspace is superadmin-only on Community Edition). Password login stays on; default superadmin `admin@windmill.dev` / `changeme` — replace it on first login (see notes below). |
| **Longhorn UI** | Storage dashboard for the cluster's persistent volumes: replicas, snapshots, S3 backups. | No application login — the NetBird group check is the only gate. |
| **n8n editor** | Workflow automation builder. The editor is mesh-only; webhooks and forms stay public with n8n's own auth. | Owner account created on first visit; credentials live in the n8n database. |
| **Supabase Studio** | Postgres dashboard + API management for the Supabase stack. The REST/Auth/Storage APIs stay public with keys/JWT. | Kong basic auth in front of Studio; username/password are generated Terraform outputs (below). |
| **OpenBao** | Credential view: one read-only KV entry per service under `platform/`, values masked with a copy button. | OIDC role `ops` through Dex — GitHub org, ops team only. Break-glass userpass `admin` for Terraform (below). |

Cluster inspection (workloads, logs, events, metrics) has no web UI: it runs
from VS Code over the same kubectl path — see [11. Monitoring](11-monitoring.md).

Generated credentials are never hardcoded. After an apps apply, retrieve
them from the layer's outputs via the `paas` flake app (run from the wrapper;
the Makefile equivalent is `make tg LAYER=apps/<env> ARGS='output -json <key>'`):

```bash
nix run github:loic-roux-404/plateforme#paas -- tg apps/local output -json supabase_dashboard_username
nix run github:loic-roux-404/plateforme#paas -- tg apps/local output -json supabase_dashboard_password
nix run github:loic-roux-404/plateforme#paas -- tg apps/local output -json n8n_encryption_key   # needed to restore imported credentials
```

## Credential view (OpenBao)

`https://openbao.mesh.<paas_base_domain>/ui/` holds one KV entry per service
under `platform/`: `github-actions` (the CI repo secrets), `dex-clients` (the
static client secrets), `node-admin` (the node's SSH login), `supabase`,
`litellm`, `windmill`. Values are masked, with a copy button per field.

- **Sign in with OIDC**, role `ops`: Dex, GitHub org, ops team only (the
  `<org>:<github_team>` groups claim). An account outside that team gets no
  token. The policy grants read and list — editing an entry is refused.
- **The contents are Terraform's**: the apps layer
  (`tf-modules-services/openbao-config`) writes them from layer outputs.
  Nothing is typed into the UI, and a wiped volume is restored by re-applying
  that layer.
- **Break-glass admin**: userpass `admin`, created by self-init on the first
  start with the `terraform-admin` policy (mounts, policies, the OIDC method,
  the entries — an auth method may not issue root tokens). It is also what the
  apps layer authenticates with. Retrieve the connection (sensitive) from the
  paas layer:

  ```bash
  nix run github:loic-roux-404/plateforme#paas -- tg paas/contabo output -json openbao
  ```

- **Trust model**: the static unseal key and that password live in the
  `openbao-bootstrap` Secret and in Terraform state. Whoever can read either
  can unseal or administer the store — the same trust domain as every other
  credential here, not a separate root of trust
  ([OpenBao's advice](https://openbao.org/docs/configuration/seal/static/)).

`enable_openbao` (paas layer, on by default) gates the server, its mesh
service, its certificate SAN and its Dex client together. Adding that client
upgrades the Dex release, so expect a brief kube-login and SSO gap while its
pod restarts.

Locally the GitHub connector is off (`enable_github_integration = false`), so
there is no human OIDC login and no groups claim: the view is reachable with
the userpass admin only. The paas layer passes the internal ACME root down as
`discovery_ca_pem` so writing the OIDC method still succeeds against pebble.

**Turning it off after the apps layer applied**: set `enable_openbao = false`
in the wrapper's `terragrunt/paas/<env>/env.hcl`, then make Terraform forget
the contents — `paas tg apps/<env> run -- state rm 'module.openbao_config[0]'`
— before applying paas, then apps. Destroying them while the server is gone
fails with `no vault token set on Client`.

**Lost or broken volume**: delete the PVC and the pod, wait for Ready, re-apply
the apps layer. Self-init runs on an empty volume only, so the same reset is
needed after any change to the bootstrap config.

## Accessing the mesh with NetBird

The NetBird CLI is installed by `make bootstrap` (home-manager package).
It is not a daemon: each login starts it, and a reboot stops it until the
next login.

```bash
# 1. Join the mesh (opens a browser for SSO; needs sudo once per boot)
sudo netbird up

# 2. Confirm you are a connected peer
netbird status          # Management: Connected, Signal: Connected, NetBird IP: 100.94.x.x

# 3. Confirm private DNS resolves a mesh host to the proxy's mesh IP.
#    Query the NetBird resolver directly: plain dig bypasses macOS scoped DNS.
dig @100.94.255.254 +short windmill.mesh.kube.test   # expect 100.94.x.x, NOT 192.168.2.100

# 4. Open the UI
open https://windmill.mesh.kube.test/

# Leave the mesh (admin URLs stop resolving)
sudo netbird down
```

`make login` (or `make login ENV=contabo`) wraps steps 1–2 for kubectl: it
starts NetBird when needed and prints the Dex kubeconfig setup command.
Your peer must be in `ops` — Terraform manages operator devices there by
machine name (`netbird_ops_peer_names` in the paas unit's `env.hcl`,
resolved to peer ids at plan time; each name must match exactly one peer).
A new machine means adding its name (the NetBird peer name, = OS hostname
by default) and applying the paas layer. A hostname change breaks the
lookup — update the list; duplicate peers from a reinstall fail the plan
until the stale one is removed in the dashboard.

Troubleshooting, in order of likelihood:

| Symptom | Cause | Fix |
|---|---|---|
| `dig` returns the public IP or nothing | plain `dig` bypasses NetBird's scoped DNS on macOS; or daemon down | query the NetBird resolver: `dig @100.94.255.254 +short …`; `sudo netbird up` |
| curl/browser hangs, `netbird status` not Connected | daemon stopped (reboot) | `sudo netbird up` |
| 403 from the proxy | peer connected but outside the service's access groups (`ops`/`ci` for longhorn/n8n; windmill/supabase/litellm accept any peer) | add the peer to the group (Terraform for operator machines) |
| TLS "unable to get local issuer" locally | keychain trusts a stale pebble CA | re-import the root: `curl -sk https://192.168.2.1:15000/roots/0 > /tmp/pebble-ca.pem && sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /tmp/pebble-ca.pem` (`trustRoot`, not `trustAsRoot` — the latter is rejected for self-signed certs and leaves the root untrusted; macOS shows a GUI authorization dialog, approve it) |
| 404 on a mesh host | you are off-mesh (public ingress has no admin Ingress) | join the mesh; 404 off-mesh is the design |
| 502 from the proxy | the app behind the service is not deployed | apply the apps layer for that app |
| ACME challenges `invalid`, pebble got 502 or wrong-app HTML | the Mac is a mesh peer: NetBird DNS sends pebble's validation to the proxy, not the ingress solver | temporarily pin the mesh hosts to the ingress IP in `/etc/hosts`, clear the cert backoff (AGENTS pitfall 28), reissue, remove the pins |
| browser resolves public IP while `dig` is fine | browser DNS-over-HTTPS bypasses NetBird DNS | disable secure DNS for the test |

Proxy-side inspection (needs kubectl access):

```bash
kubectl --context plateforme -n netbird logs deploy/netbird-proxy --tail=50
kubectl --context plateforme -n netbird get certificate,secret
```

## Notes

- **Windmill default login**: replace the default superadmin account
  (`admin@windmill.dev` / `changeme`) on first login, so mesh access is
  not the only account gate.
- **Prod TLS**: the local http-01 trick needs the mesh SANs to resolve
  publicly for Let's Encrypt. Decide in the prod window: public A
  records for the mesh names (404 off-mesh, challenge-only ingresses)
  vs DNS-01 with a Gandi webhook for cert-manager.

Parked stack improvements live in `.agent/plans/plan-mesh-improvements.md`
(local, not published).
