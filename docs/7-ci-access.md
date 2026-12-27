# CI cluster access

GitHub Actions reaches the cluster over the NetBird mesh and authenticates
through Dex. There is **no static ServiceAccount token** — Dex is the only
kube login method, for people and CI alike.

## The ephemeral setup key

`tf-root-paas` creates a NetBird setup key when `enable_mesh` is on and
`netbird_api_token` is set (the GitHub integration only decides whether it
is written to the org's repos):

- reusable, **ephemeral** (peers vanish ~10 min after disconnect), group
  `ci` (must exist — Terraform reads it, never creates it; while missing,
  the paas plan stops with `Error: No match` on `data.netbird_group.ci`),
- rotates every 12 h on apply, expires after `netbird_ci_key_lifetime_hours`
  (24 h by default, days in prod), 100 registrations. **An expired key locks CI
  out**: the paas apply that rotates it needs the mesh join the key enables, so
  it can only be renewed by a local targeted rotation — see
  [12. State and CD](12-state-cd.md),
- published as the repo secret `NETBIRD_SETUP_KEY` when the GitHub
  integration is on, to every org repo *and* every repo in
  `netbird_ci_extra_secret_repos` (list the user-owned repo that hosts the
  workflow there); otherwise publish by hand after every rotation:

```bash
paas tg paas/local output -raw netbird_ci_setup_key | gh secret set NETBIRD_SETUP_KEY --repo <owner>/<repo>
```

## Hosted runners: `setup-kube-dex`

The action joins NetBird with the setup key, exchanges the GitHub OIDC
token at Dex, and writes a kubeconfig (Dex token exchange, group `ci` →
RBAC via the `ci-edit` ClusterRole):

```yaml
      - name: Get Tokens and Kubeconfig over the mesh
        id: tokens
        uses: loic-roux-404/plateforme/.github/actions/setup-kube-dex@main
        with:
          netbird-setup-key: ${{ secrets.NETBIRD_SETUP_KEY }}
          netbird-version: 0.82.0          # keep in step with the node client
          dex-url: ${{ vars.DEX_URL }}
          k8s-api-url: ${{ vars.K8S_API_URL }}   # https://kube.mesh.<domain>:6443
          dex-client-id: ${{ secrets.DEX_CLIENT_ID }}
          dex-client-secret: ${{ secrets.DEX_CLIENT_SECRET }}
          kube-ca: ${{ secrets.KUBE_CA }}
```

- Job permissions: `id-token: write`, `contents: read`.
- Outputs: `kubeconfig-path` (default `~/.kube/config`, mode 0600) and
  `dex-token`.
- Repo variables come from the paas layer: `DEX_URL`, `K8S_API_URL`
  (mesh host), `S3_*`; secrets: `KUBE_CA`, `DEX_CLIENT_ID/SECRET`,
  `NETBIRD_SETUP_KEY`.

## In-cluster runners

No NetBird needed: same Dex exchange with
`k8s-api-url: https://kubernetes.default.svc:443` (`setup-kube-oidc`
directly). They cannot repair a down cluster — keep the hosted path for
platform work.

## Testing platform CI changes

Never add test secrets to plateforme. Use a temporary workflow in
`org-404/cms-hugo` (the consumer test environment): side-branch workflows
need a `push` trigger (`workflow_dispatch` only starts workflows on the
default branch).

Proven mesh-path run: 49166248325 (2026-12-13, local cluster) — runner
joined `ci` with the setup key, exchanged the GitHub OIDC token at Dex
over the mesh (`kubectl auth whoami` = `org-404`, not `system:admin`),
read pods in an authorized namespace, and reached `longhorn.mesh` through
the reverse proxy with HTTP 200 (never the old allowlist 403). The earlier
run 48402412365 proved the Dex exchange only: it used the repo variable
`K8S_API_URL` (the prod public endpoint), so the apiserver was not reached
through the mesh.

Test-workflow gotchas (all hit in that run):

- **Wait for the peer map**: right after `netbird up` the node peer can be
  absent from the runner's map for ~10 s; connecting immediately gives
  `No route to host`. Poll `netbird status -d` for the node IP first.
- **`kube-ca` is base64**: `setup-kube-oidc` interpolates the input straight
  into `certificate-authority-data`. The `k3s_config` output's
  `cluster_ca_certificate` is PEM — base64-encode it first, or kubectl
  fails with `illegal base64 data at input byte 0`.
- **CI RBAC is namespace-scoped**: `ci-edit` binds the Dex user per
  namespace (`ci_authorized_namespaces` + repos + ARC). `kubectl get
  namespaces` is forbidden by design; test inside an authorized namespace.
- **Local hosts need `/etc/hosts` for dex only**: `dex.<domain>` is not in
  the mesh DNS zone — point it at the node IP (public ingress).
  `kube.mesh.<domain>` resolves on the mesh: its A record is
  Terraform-managed (`netbird_dns_record.kube` in `tf-root-paas`, node peer
  IP looked up by peer name). The apiserver cert SAN covers
  `kube.mesh.<domain>`. Trust the pebble root via `NODE_EXTRA_CA_CERTS`
  (Dex exchange) and `--cacert` (curl).
- **Never clobber the consumer's prod vars/secrets**: cms-hugo's `DEX_URL`,
  `K8S_API_URL`, `DEX_CLIENT_*`, `KUBE_CA` point at prod. Inline local
  values in the temporary workflow and use throwaway secret names.

## Gotchas

- The `ci` group gate is identity-based: a runner peer outside `ci` gets no
  RBAC even with a valid Dex token.
- Admin-UI reachability from CI is a separate concern (NetBird access
  groups), see [5. NetBird admin access](5-mesh-access.md).