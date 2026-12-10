# Mesh access: NetBird network, Dex identity

Operator runbook for Plan C. The code that supports it is in this repository;
**nothing here is applied by the code change**. NetBird is only the network path
and the only gate on the admin UIs: oauth2-proxy was removed. Dex stays the
single kube login method for people and CI. The local libvirt environment runs
with the mesh on as well.

Read the whole page before Phase 3. Phase 0 (the dump, only needed for a
rebuild) and the in-place-versus-rebuild decision are not repeated here.

## What the code does

| Piece | Where | Behaviour |
|---|---|---|
| `paas.mesh.enable` (default false) | `nixos-options/default.nix` | Enrols the node in NetBird as a plain WireGuard peer via `services.netbird.clients.wt0` (setup key from the SOPS secret `netbirdSetupKey`), adds `<paas.mesh.host>.mesh.<paas_base_domain>` to the apiserver `tls-san`, and accepts 6443 on `wt0`. `paas.mesh.enable = true` is set for prod in `nixos/contabo-master-0.nix` (deploy-contabo only). |
| `paas.user.emergencyKeys` (default `[]`) | `nixos-options/default.nix`, used in `nixos/configuration.nix` | Extra SSH public keys authorized next to `paas.user.key`, for `admin` and `reader` alike (shared `userSshConfig`). A public key is not a secret. |
| `paas.user.sshGate` (default false) | `nixos-options/default.nix`, `nixos/deploy.nix` | Activation script `ssh-gate` (after `setupSecrets`) loads the sops template `sshgate.nft` (`nixos/deploy.nix`) with `nft -f`: an nft table `inet sshgate` that allows TCP 22 only from the IPv4 addresses in the SOPS secret `sshAllowlist` (a comma-separated list; `nft` rejects any other shape) and from every interface other than `ens18`, i.e. the mesh. Off, empty or a failed apply leaves port 22 open to every source. |
| Prod firewall | `nixos/contabo.nix` and `nixos/contabo-master-0.nix` | `allowedTCPPorts = lib.mkForce [ 22 80 443 6443 ]`, `allowedUDPPorts = lib.mkForce [ 51820 ]`, plus `extraCommands` accepting 6443/10250 from the pod and service CIDRs on any interface but `ens18`. Both files carry the TCP list. |
| `enable_dex` (must stay true) | `tf-root-paas` | Dex is the only kube login method. The ServiceAccount-token and admin-certificate paths are removed; validation rejects `enable_dex = false`. Dex does not gate the admin UIs. |
| `enable_mesh` (default false, must be true) | `tf-root-paas`, `tf-root-apps` | Admin UIs move to `<app>.mesh.<paas_base_domain>` with `allowlist-source-range` **and** `whitelist-source-range` = `100.64.0.0/10`. The allowlist is the only gate on the admin UIs (oauth2-proxy was removed), so validation rejects `enable_mesh = false`. The apps layer refuses a `/` path in `n8n_public_paths` / `supabase_public_paths`. |
| Split Ingresses | `tf-modules-services/{n8n,supabase}`, `tf-modules-services/appsmith`, `tf-modules-k8s/longhorn` | Public host carries only the public paths; a second Ingress (`n8n-admin`, `supabase-admin`) or the appsmith/longhorn Ingress carries `/` on the `mesh.` host with the allowlist. |
| CI access | `tf-root-paas` | When `enable_mesh` is on and `netbird_api_token` is set, creates an ephemeral NetBird setup key in group `ci` (reusable, 12-hour rotation, 24-hour expiry) and exposes it as the sensitive output `netbird_ci_setup_key`. With the GitHub integration on, it is also published as repo secret `NETBIRD_SETUP_KEY`. CI then authenticates to Kubernetes only through the Dex GitHub token exchange. `K8S_API_URL` is built from `k3s_endpoint` (the mesh host when `api_endpoint` is set). |
| `*.mesh` DNS | `tf-modules-cloud/gandi` | Public wildcard `*.mesh.<paas_base_domain>` → the node's public IP, so Let's Encrypt HTTP-01 can issue the admin-host certificates. Mesh devices resolve those names through the NetBird custom zone instead. |
| Endpoint | `tf-modules-cloud/k3s-get-config`, `tf-root-network` input `api_endpoint` | `k3s_endpoint` = `api_endpoint` when set, else the node address. `make login` configures the Dex OIDC kubeconfig at that endpoint. |
| Operator machine | `tf-root-paas` output `oidc_login_setup_command_ops` | With the mesh on, `make login` (or `paas login`) first joins the machine to NetBird with `sudo netbird up`, which opens the SSO login in a browser when the machine is not a connected peer. It then configures the Dex kubeconfig. `make bootstrap` installs the client. |

Hosts after Phase 4:

| Hostname | Paths | Reached by | Auth |
|---|---|---|---|
| `n8n.<domain>` | `/webhook`, `/webhook-waiting`, `/form`, `/form-waiting` | everyone | n8n's own (Header, Basic, JWT, HMAC) |
| `n8n.mesh.<domain>` | `/` | mesh only | n8n local account |
| `supabase.<domain>` | `/auth/v1`, `/rest/v1`, `/storage/v1`, `/realtime/v1`, `/functions/v1` | everyone | Kong `apikey` / JWT |
| `supabase.mesh.<domain>` | `/` | mesh only | Kong basic-auth |
| `appsmith.mesh.<domain>` | `/` | mesh only | form login |
| `longhorn.mesh.<domain>` | `/` | mesh only | none: the allowlist is the gate |
| `kube.mesh.<domain>` | no Ingress, TCP 6443 on `wt0` | mesh only | Dex OIDC (kubectl) or Dex GitHub token exchange (CI) |

## Phase 1 — NetBird account

In the NetBird dashboard, before touching the node:

1. Groups: `servers` (the node), `ops` (people, by hand), `ci` (runners).
2. DNS → Custom Zones: zone `mesh.<paas_base_domain>`, distribution group `ops` (add `ci` if runners must resolve it). Add the `kube` A record once the node has its address (Phase 3, step 2).
3. DNS → Nameservers: one nameserver group with the same distribution group. macOS, Windows and mobile clients only apply NetBird DNS when at least one nameserver is configured; Linux clients always do.
4. Settings → Clients: **Enable Lazy Connections off**. Accounts created on NetBird v0.74.0 or later have it on by default, and a lazy laptop tears down idle tunnels.
5. Setup keys: one **reusable** key with auto-assigned group `servers` for the node (no expiry). The CI key is not created by hand: `tf-root-paas` creates a reusable + ephemeral key in group `ci`, rotates it on apply, and publishes it as the GitHub secret `NETBIRD_SETUP_KEY`. An ephemeral peer is removed after about 10 minutes offline; the generated key allows up to 100 runner registrations before rotation.
6. Settings → Authentication: peer session expiration applies only to peers that signed in with SSO. Setup-key peers are exempt, so the node and CI do not expire.
7. Policies: the default policy is enough for one operator. If you write your own, delete the default — a custom policy only adds to it.

## Phase 3 — the node joins, the apiserver moves, 6443 closes

The edits below are in **this** repository (`nixos/*`); the values are in the
wrapper. Commit and publish the plateforme revision first, then bump the
wrapper pin (`make update`) — the deploy builds `deploy-contabo` from the
pinned revision, so an unpinned edit never reaches the node.

Rebuilding a fresh node instead of migrating in place? Do the step-4 edit
(remove 6443 from both firewall lists) **before** `paas build initial-contabo`:
the committed lists keep 6443 open because the in-place migration needs it
until step 4. Everything else in this page is the same either way.

### 1. Emergency key, setup key, first apply

Generate the rescue pair once, outside the repository:

```bash
ssh-keygen -t ed25519 -a 100 -f ~/.ssh/id_ed25519_paas-rescue -C paas-rescue
```

Keep the private key in the password manager and on an offline backup; the
public key may live in the repo. Authorize it in `nixos/contabo.nix` (part of
both Contabo images):

```nix
  paas.user.emergencyKeys = [
    "ssh-ed25519 AAAA… paas-rescue"
  ];
```

Put the Phase 1 key and your home IPv4 address in the wrapper's `prod.yaml`:

```yaml
netbird_setup_key: "<reusable setup key, group servers>"
ssh_allowlist:
  - "<your home public IPv4>"
```

`sops prod.yaml` in the wrapper. The network unit reads both keys through
`terragrunt/network/contabo/env.hcl`. plateforme's in-repo copy already has the
two inputs; check that the wrapper's own copy has them too (add them if not):

```hcl
    netbird_setup_key = try(local.secret_vars.netbird_setup_key, "")
    ssh_allowlist     = try(local.secret_vars.ssh_allowlist, [])
```

Both are `try(...)`-guarded, so a value missing from `prod.yaml` is just empty.
Do **not** add `api_endpoint` yet — step 3 does that.

Apply the network layer, with the gate still off and OIDC still on:

```bash
paas tg network/contabo apply -auto-approve     # in-repo tree: make terragrunt/network/contabo
```

This deploy enrols the node (`netbird-wt0.service`, `netbird-wt0-login.service`),
adds the mesh SAN to the apiserver certificate (the rke2 restart trigger
regenerates it) and authorizes the rescue key. An empty `netbird_setup_key`
makes `netbird-wt0-login.service` fail and the node stays off the mesh; fill
`prod.yaml` before this apply.

Test the rescue key on the public address while the gate is off:

```bash
ssh -4 -i ~/.ssh/id_ed25519_paas-rescue -o IdentitiesOnly=yes admin@<public ip>
```

### 2. Read the mesh address, create the `kube` record

```bash
ssh admin@<public ip> sudo netbird-wt0 status --ipv4     # -> 100.x.y.z
ssh admin@<public ip> sudo systemctl status netbird-wt0 netbird-wt0-login
```

In the NetBird custom zone `mesh.<paas_base_domain>`, add the A record `kube` →
that `100.x.y.z`.

### 3. Point the endpoint at the mesh, prove the mesh path

Set the endpoint in `terragrunt/network/contabo/env.hcl` (`input_vars`):

```hcl
    api_endpoint = "kube.mesh.${local.secret_vars.paas_base_domain}"
```

Apply the network layer again, then the paas layer once. The paas apply is
the first proof that Terraform reaches the apiserver over the mesh: expect no
resource change, only the provider endpoint and the outputs following
`k3s_endpoint`. It also rewrites the repo variable `K8S_API_URL` to the mesh
host, so GitHub-hosted jobs that talk to the cluster fail from here until
Phase 6 wires them to the mesh — do Phase 6 first if CI must keep running.

```bash
paas tg paas/contabo apply -auto-approve        # in-repo tree: make terragrunt/paas/contabo
```

Then configure the Dex kubeconfig and test it. `make login` uses the
`oidc_login_setup_command_ops` output and configures the cluster at
`k3s_endpoint` (the mesh host):

```bash
eval "$(make login ENV=contabo)"
kubectl --context plateforme get nodes
kubectl --context plateforme -n kube-system get pods

openssl s_client -connect kube.mesh.<domain>:6443 -servername kube.mesh.<domain> </dev/null 2>/dev/null \
  | openssl x509 -noout -text | grep -A1 'Subject Alternative Name'
# the SAN list must contain kube.mesh.<domain>
```

The SAN is there because the first apply added it to `tls-san`; the rke2
restart trigger regenerates the serving certificate on that switch. There is no
identity switch in this plan: Dex stays the kube login method.

Do not continue if the mesh endpoint is unreachable or the pods are not
Running.

### 4. Three gates, then remove 6443 from both lists

Before 6443 leaves the public interface, check:

1. **Escape hatch.** Open a tunnel to the node's loopback apiserver and confirm
   it answers:
   ```bash
   ssh -N -L 6443:127.0.0.1:6443 admin@<public ip>
   curl -k https://127.0.0.1:6443/readyz        # in a second terminal: any HTTP answer, no connection error
   ```
2. **The mesh path survives reboots.** Reboot twice and run
   `kubectl --context plateforme get nodes` after each boot (this exercises the
   public `*.mesh` A record, the NetBird zone, the tunnel and the certificate).
3. **CI is decided.** Either Phase 6 is wired (ephemeral key + `setup-kube-dex`),
   or CI still needs the public port — then postpone this step.

Edit **both** files: `nixos/contabo.nix`
(`allowedTCPPorts = lib.mkForce [ 22 80 443 6443 ];` → `[ 22 80 443 ]`) and
`nixos/contabo-master-0.nix` (`interfaces.ens18.allowedTCPPorts`). The
`extraCommands` rules keep 6443/10250 reachable from the pod and service CIDRs;
loopback stays open for etcd and the rke2 supervisor. Apply the network layer.

Verify from the internet: 6443 times out. On the node
(`kubectl --context plateforme -n kube-system get pods`), everything stays
Running.

### 5. Rescue system (optional, maintenance window)

Rehearse the Contabo rescue system (`cntb rescue`) or the VNC console once. It
reboots the node; the console password comes from SOPS after the first deploy.
Keep it next to the rescue key.

### 6. Switch the SSH gate on

Hold an emergency-key SSH session open for the whole deploy. Set, in
`nixos/contabo.nix`:

```nix
  paas.user.sshGate = true;
```

Apply the network layer. The activation script re-reads `sshAllowlist` from
SOPS and rebuilds the table (`ssh-gate: narrowing public SSH to the sops
allowlist` in the activation log). Verify:

```bash
ssh -4 -i ~/.ssh/id_ed25519_paas-rescue -o IdentitiesOnly=yes admin@<public ip>
ssh admin@<public ip> sudo nft list table inet sshgate
```

SSH on the mesh (`wt0`) is not gated. A connection from an address outside the
list times out; an allowlist change needs a new deploy (from the mesh if the
new address is not yet in the list).

## Phase 4 — mesh admin gates, Dex stays

There is no identity switch. Keep `enable_dex = true`; do not touch
`paas.kube.apiserverOidcAuthn`.

1. Paas layer: in `terragrunt/paas/contabo/env.hcl` (`input_vars`), keep Dex
   on and enable the mesh admin gates:

   ```hcl
       enable_dex  = true
       enable_mesh = true
   ```

   Put the NetBird Management API personal access token in the wrapper's
   `prod.yaml` as `netbird_api_token`. It creates the ephemeral CI key, and is
   required as soon as the mesh and the GitHub integration are both on.
2. Apply the paas layer, then use the Dex kubeconfig as usual. `make bootstrap`
   installs the NetBird client on the operator machine, and the login command
   joins that machine to NetBird first (browser login when it is not a
   connected peer yet):

   ```bash
   eval "$(make login ENV=contabo)"
   kubectl --context plateforme get --raw=/readyz    # ok
   kubectl --context plateforme -n kube-system get pods
   ```

   Dex stays as the kube login method. The oauth2-proxy release, its Ingress
   and its Dex static client are removed; the admin Ingresses keep the mesh
   allowlist as their only gate. The ephemeral CI key is created and written to
   the `NETBIRD_SETUP_KEY` repo secret, and `K8S_API_URL` is rewritten to the
   mesh host. cert-manager leaves the `oauth2.<domain>-tls` Secret behind; no
   Ingress uses it any more, so delete it by hand:

   ```bash
   kubectl --context plateforme -n dex delete secret oauth2.<domain>-tls
   ```
3. Apps layer: apply.

## Phase 5 — the admin hosts, one at a time

For each of n8n, supabase, appsmith and Longhorn: add its A record to the
NetBird zone (Phase 1), apply the apps layer (Longhorn is in the paas layer),
then check from a laptop on the mesh and once with the NetBird app switched
off.

| Check | On the mesh | Off the mesh |
|---|---|---|
| `dig +short <app>.mesh.<domain>` | the node's `100.x` address | the public IP |
| `curl -sI https://<app>.mesh.<domain>/ \| head -1` | 200, or the app's login redirect | 403 |
| `curl -sI https://n8n.<domain>/ \| head -1` | 404 | 404 |
| `curl -sI https://n8n.<domain>/webhook/<id>` without the header | 401 | 401 |
| `curl -sI https://supabase.<domain>/rest/v1/` without `apikey` | 401 | 401 |
| `curl -sI https://<site>.<domain>/` (namespace `cms-hugo`) | 200 | 200 |

A 403 is the allowlist working. A laptop with NetBird off resolving the public
address looks like an outage; check the NetBird tray before debugging the app.

## Phase 6 — CI

`tf-root-paas` creates the ephemeral CI key and stores it as the GitHub secret
`NETBIRD_SETUP_KEY`. It requires `netbird_api_token` in the wrapper's SOPS file
and an existing NetBird group named by `netbird_ci_group` (default `ci`).
Terraform does not create that group (Phase 1 does): while it is missing, the
paas plan stops with `Error: No match` on `data.netbird_group.ci`.
The key is reusable, ephemeral, rotates every 12 hours on apply, and expires after
24 hours. Run a paas apply at least twice a day to rotate it before expiry.

Without the GitHub integration (the local environment), nothing is written to
GitHub. Publish the key to the repository under test by hand. The pipe keeps
the value out of the terminal, and it must be run again after every rotation:

```bash
paas tg paas/local output -raw netbird_ci_setup_key | gh secret set NETBIRD_SETUP_KEY --repo <owner>/<repo>
```

GitHub-hosted runners use `setup-kube-dex`: it joins NetBird with that key,
then exchanges the GitHub OIDC token at Dex and writes the kubeconfig. Dex is
the only kube login method here too — there is no static ServiceAccount token.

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

The job needs `id-token: write` and `contents: read`. The action writes the
kubeconfig (default `~/.kube/config`, override with `kubeconfig-path`) and
exposes `kubeconfig-path` and `dex-token` outputs. An ephemeral peer is removed
after about 10 minutes offline, so hosted runners do not accumulate as machines.

In-cluster runners need no NetBird. They use the same Dex exchange with
`k8s-api-url: https://kubernetes.default.svc:443` (`setup-kube-oidc` directly,
without the NetBird join). They cannot repair a cluster that is down, so keep
the hosted path.

## Rollback and gotchas

- **Gate off**: `sudo nft delete table inet sshgate` reopens port 22 to every
  source immediately; also set `paas.user.sshGate = false`, or the next
  activation recreates it.
- **6443 back**: put it in the two lists of `nixos/contabo.nix` and
  `nixos/contabo-master-0.nix`, then apply the network layer. Deploying needs
  SSH only, on the public interface or the mesh.
- **`use-forwarded-headers` must stay false.** If it is switched on, a client
  can forge an address in `100.64.0.0/10` and walk through the allowlist.
- **The admin UIs have one gate only.** oauth2-proxy was removed, so an admin
  Ingress without the two allowlist annotations is public. `enable_mesh` cannot
  be false (validation rejects it), and `tf-root-paas/paas.tftest.hcl` checks
  that `admin_ingress_annotations` holds the allowlist and nothing else.
- **A `/` on a public host reopens the admin UI.** The `n8n_public_paths` and
  `supabase_public_paths` validations refuse it at plan time; do not bypass
  them with a different variable.
- **The `mesh.` names are not secret.** The wildcard record and certificate
  transparency logs expose them.
- **The rescue key is generated by the operator** and stored outside the repo
  (password manager + offline backup). The repo only ever holds the public key.
- **A stale allowlist blocks the deployment path too.** If the home address
  changes, deploy from the mesh; if the mesh is also down, use the rescue
  system or the console.
- **IPv4 only.** The gate drops SSH over IPv6 to the public address; connect
  with `ssh -4` or over the mesh.
- **The node is one NetBird peer**: kubectl, SSH over the mesh and every admin
  UI share it. Port 22 with the rescue key is the only door that does not
  depend on NetBird.
