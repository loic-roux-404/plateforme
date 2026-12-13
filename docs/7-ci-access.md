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
- rotates every 12 h on apply, expires after 24 h, 100 registrations —
  **apply paas at least twice a day** to keep it alive,
- published as the repo secret `NETBIRD_SETUP_KEY` when the GitHub
  integration is on; otherwise publish by hand after every rotation:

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
default branch). Proven run: 48402412365 — runner joined NetBird, got a
kubeconfig via Dex (`org-404`), ran `kubectl -n cms-hugo get
statefulset,deploy`. Evidence: `.agent/plans/test-netbird-ci-access.*`.

## Gotchas

- `uses: <org>/<repo>/.github/actions/<name>@<ref>` fails at "Set up job"
  if the ref tracks dangling symlinks under `.claude/skills` — they are
  untracked now; effective on GitHub once pushed.
- The `ci` group gate is identity-based: a runner peer outside `ci` gets no
  RBAC even with a valid Dex token.
- Admin-UI reachability from CI is a separate concern (NetBird access
  groups), see [5. NetBird admin access](5-mesh-access.md).