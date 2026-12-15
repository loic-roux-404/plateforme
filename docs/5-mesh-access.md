# NetBird admin access

Admin UIs (n8n editor, Supabase Studio, Windmill, Longhorn) are reachable
**only by NetBird peers in the `ops`/`ci` groups**, with TLS and friendly
hostnames. Public apps keep their own auth on the public ingress; kubectl
keeps the `wt0` + Dex path; SSH is gated separately (see
[6. Nix options](6-nix-options.md)); CI access has its own page
([7. CI access](7-ci-access.md)).

## URLs

Mesh hostnames resolve **only while your machine is a connected NetBird
peer in `ops` (people) or `ci` (runners)** — NetBird serves them through
private DNS. Off the mesh the names do not resolve to the proxy, and the
public ingress returns 404 for them: there is no admin Ingress at all.

### Testing (local libvirt environment)

| Service | URL | Gate |
|---|---|---|
| Windmill | `https://windmill.mesh.kube.test/` | NetBird `ops`/`ci` |
| Longhorn UI | `https://longhorn.mesh.kube.test/` | NetBird `ops`/`ci` |
| n8n editor | `https://n8n.mesh.kube.test/` | NetBird `ops`/`ci` |
| Supabase Studio | `https://supabase.mesh.kube.test/` | NetBird `ops`/`ci` + Kong basic auth |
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
| Windmill | `https://windmill.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` |
| Longhorn UI | `https://longhorn.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` |
| n8n editor | `https://n8n.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` |
| Supabase Studio | `https://supabase.mesh.<paas_base_domain>/` | NetBird `ops`/`ci` + Kong basic auth |
| n8n webhooks/forms | `https://n8n.<paas_base_domain>/webhook…` | public, n8n's own auth |
| Supabase API | `https://supabase.<paas_base_domain>/auth/v1…` | public, API keys/JWT |
| Dex (kube login) | `https://dex.<paas_base_domain>` | public OIDC |
| Kubernetes API | `https://kube.mesh.<paas_base_domain>:6443` | NetBird peer + Dex OIDC |

Join the mesh first: `make login` (or `make login ENV=contabo`) starts
`sudo netbird up` when the machine is not a connected peer, then prints
the Dex kubeconfig setup. The operator machine's peer is managed into the
`ops` group by Terraform (`netbird_ops_peers`); CI runners join `ci` with
the ephemeral setup key.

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
    X->>X: map source to peer, check ops/ci groups
    alt peer in ops or ci
        X->>S: HTTP direct_upstream (cluster DNS)
        S-->>X: response
        X-->>P: 200/302 + identity headers upstream
    else peer outside groups
        X-->>P: 403
    end
```

### Components

- **BYOP proxy pod** (`tf-modules-k8s/netbird-proxy`, paas layer):
  `netbirdio/reverse-proxy` in embedded mode (`NB_PROXY_PRIVATE=true`).
  NetBird Cloud's shared proxy clusters do not advertise the `Private`
  capability; an account cluster with an embedded peer does. The proxy
  token is created by Terraform (`restful_operation.proxy_token`) from
  the management PAT.
- **NetBird-Only Access**: the proxy resolves the caller back to a NetBird
  peer through its WireGuard tunnel and checks the service's access
  groups (`ops`, `ci`). No login page, no source-IP guess. Peers outside
  the groups get 403; off-mesh callers cannot reach the proxy at all.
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
  `Certificate` (all four admin hosts) feeds the proxy in static cert
  mode; cert-manager's http-01 solver creates transient public challenge
  Ingresses per SAN, so issuance works without any admin public ingress.
  Rotation hot-reloads. The mesh DNS zone and the `ops` group are
  Terraform-managed in `tf-root-paas`; the `kube.mesh.<domain>` A record
  (kubectl path) is too — `netbird_dns_record.kube`, content looked up
  from the node peer by name (`node_hostname`, default `nixos`).
- **Terraform layout**: the four services are `restful_resource` objects
  (magodo/restful) against the management API — the `netbirdio/netbird`
  provider has no `private`/`access_groups` fields. Zone, ops group, CI
  setup key and the proxy token operation live in `tf-root-paas`; the
  network layer keeps only the node deploy, `wt0` peer and SSH gate.

## What each service is

| Service | What it does | Signing in |
|---|---|---|
| **Windmill** | Code-first workflows, scripts and internal apps over your databases and APIs. | Default superadmin `admin@windmill.dev` / `changeme` — replace the account on first login (see development notes). |
| **Longhorn UI** | Storage dashboard for the cluster's persistent volumes: replicas, snapshots, S3 backups. | No application login — the NetBird group check is the only gate. |
| **n8n editor** | Workflow automation builder. The editor is mesh-only; webhooks and forms stay public with n8n's own auth. | Owner account created on first visit; credentials live in the n8n database. |
| **Supabase Studio** | Postgres dashboard + API management for the Supabase stack. The REST/Auth/Storage APIs stay public with keys/JWT. | Kong basic auth in front of Studio; username/password are generated Terraform outputs (below). |

Generated credentials are never hardcoded. After an apps apply, retrieve
them from the layer's outputs (wrapper `paas` script shown; the in-repo
Makefile equivalent is `make terragrunt/apps/<env> 1='output -json <key>'`):

```bash
paas tg apps/local output -json supabase_dashboard_username
paas tg apps/local output -json supabase_dashboard_password
paas tg apps/local output -json n8n_encryption_key   # needed to restore imported credentials
```

## Accessing the mesh with NetBird

The NetBird CLI is installed by `make bootstrap` (home-manager package).
It is not a daemon: each login starts it, and a reboot stops it until the
next login.

```bash
# 1. Join the mesh (opens a browser for SSO; needs sudo once per boot)
sudo netbird up

# 2. Confirm you are a connected peer
netbird status          # Management: Connected, Signal: Connected, NetBird IP: 100.94.x.x

# 3. Confirm private DNS resolves a mesh host to the proxy's mesh IP
dig +short windmill.mesh.kube.test        # expect 100.94.x.x, NOT 192.168.2.100

# 4. Open the UI
open https://windmill.mesh.kube.test/

# Leave the mesh (admin URLs stop resolving)
sudo netbird down
```

`make login` (or `make login ENV=contabo`) wraps steps 1–2 for kubectl: it
starts NetBird when needed and prints the Dex kubeconfig setup command.
Your peer must be in `ops` — Terraform manages the operator peer id there
(`netbird_ops_peers` in the paas unit's `env.hcl`); a new machine means
adding its peer id (dashboard Peers page) and applying the paas layer.

Troubleshooting, in order of likelihood:

| Symptom | Cause | Fix |
|---|---|---|
| `dig` returns the public IP or nothing | daemon down, or peer not in `ops`/`ci` | `sudo netbird up`; check group membership in the dashboard |
| curl/browser hangs, `netbird status` not Connected | daemon stopped (reboot) | `sudo netbird up` |
| 403 from the proxy | peer connected but outside `ops`/`ci` | add the peer to the group (Terraform for operator machines) |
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

## Development notes (improving the stack)

Parked improvements, roughly in value order:

1. **Pebble CA rotation trust**: activation now imports `roots/0` (it
   used to import `intermediates/0` as a trust anchor, which goes stale
   on every CA rotation). Rotation still needs a re-bootstrap or the
   manual import above — automate it (a launchd watcher on
   `/roots/0` fingerprint, or an activation hook on pebble restart).
2. **Proxy identity persistence**: upstream 0.82 keeps the embedded peer
   identity in memory; every restart registers new peers. Track NetBird
   proxy releases for a state-path option, then mount a PVC again; until
   then, alert on account peer-count growth.
3. **Provider gap**: `netbirdio/netbird` has no `private`/`access_groups`
   on reverse-proxy services (checked 0.0.11 and `main`). File/upvote an
   upstream issue; migrate the four `restful_resource` services back to
   the native provider when it ships — removes the restful dependency
   and its drift semantics.
4. **Ghost-pod watchdog**: the single node developed a kubelet/containerd
   desync (pods `Running` with dead containers, stuck `Terminating`),
   which cascaded into CoreDNS, longhorn webhook and CSI failures. A
   node reboot clears it; a watchdog comparing kubelet phases against
   `crictl ps` reality would catch it before helm timeouts do.
5. **Windmill default login**: replace the default superadmin account
   (`admin@windmill.dev` / `changeme`) on first login, so mesh access is
   not the only account gate.
6. **Identity headers → app authz**: `X-NetBird-User`/`X-NetBird-Groups`
   arrive on every proxied request; they can feed per-app authorization
   later. Trust them only behind the NetBird-Only service — a client that
   reaches a backend directly can forge them.
7. **Prod TLS**: the local http-01 trick needs the mesh SANs to resolve
   publicly for Let's Encrypt. Decide in the prod window: public A
   records for the mesh names (404 off-mesh, challenge-only ingresses)
   vs DNS-01 with a Gandi webhook for cert-manager.
8. **CI parity as a permanent test**: the cms-hugo temporary-workflow
   pattern (runner joins `ci`, reaches an admin host, Dex exchange)
   should become a scheduled workflow, plus a negative test with a peer
   outside `ops`/`ci` expecting 403.
