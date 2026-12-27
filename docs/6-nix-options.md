# Nix options (`paas.*`)

Reference for the custom NixOS option namespace this stack provides.
Source of truth: `nixos-options/default.nix`; consumed by the node configs
in `nixos/` (local VM and Contabo) and, for `aiStack`, by the darwin modules.
Set them in a node configuration (e.g. `nixos/contabo-master-0.nix`) or via
the wrapper; the Terraform network layer uploads the matching transient
SOPS secrets.

## Node enrolment and mesh

| Option | Type | Default | Purpose |
|---|---|---|---|
| `paas.mesh.enable` | bool | `false` | Join the NetBird mesh as a plain WireGuard peer. Enrols `services.netbird.clients.wt0` with the transient secret `netbirdSetupKey`, enables NetBird private DNS for mesh-hosted services, accepts the apiserver on `wt0:6443`, adds the mesh hostname to `tls-san`. |
| `paas.mesh.host` | str | `"kube"` | Apiserver hostname inside the mesh zone: `<host>.mesh.<paasDomain>` (the SOPS secret `paasDomain`, never `dns.name`). |
| `paas.dns.name` | str | `"kube.test"` | Cluster domain (`cluster-domain` in the rendered rke2 config). Must stay explicit: omitting it desyncs apiserver and controller-manager token audiences. |
| `paas.dns.dest-ips` | list str | `["127.0.0.1"]` | Target IPs for `dns.name` (local dev only). |
| `paas.kube.apiserverOidcAuthn` | bool | `true` | Wire `--authentication-config` (Dex JWT issuer) into rke2. **Must be false on a fresh node** until Dex exists, or all pod service-account tokens fail (Canal CrashLoop, node NotReady). `paas reset` phases it via the `deploy-bootstrap` flake attr. |
| `paas.kube.importLocalAcmeCa` | bool | `false` | Trust the local pebble root CA (secret `pebbleRootCa`) in the host trust store so the apiserver can verify the Dex ingress cert during OIDC discovery. Local only. |
| `paas.dex.dexClientId` | str | `"dex-paas-org-404"` | Dex client ID in the legacy oidc-issuer args. |

Enrolment flow: the network layer writes `netbirdSetupKey` (and
`paasDomain`) as transient SOPS secrets; with `paas.mesh.enable = true` the
node boots `netbird-wt0.service` + `netbird-wt0-login.service` (CLI:
`netbird-wt0`). Session expiry recovery: stop `netbird-wt0-login`, restart
`netbird-wt0`, start `netbird-wt0-login`.

## SSH access and the gate

| Option | Type | Default | Purpose |
|---|---|---|---|
| `paas.user.name` | str | `"admin"` | Operator user on the node. |
| `paas.user.key` | str | operator key | Main SSH public key. |
| `paas.user.emergencyKeys` | list str | `[]` | Rescue public keys, authorized next to `user.key` for `admin` **and** `reader`. Generate with `ssh-keygen -t ed25519 -a 100 -f ~/.ssh/id_ed25519_paas-rescue -C paas-rescue`; keep the private key in a password manager + offline backup. A public key is not a secret. |
| `paas.user.defaultPassword` | str | hashed | Console password hash (SSH is keys-only). |
| `paas.user.sshGate` | bool | `false` | Narrow public SSH (TCP 22 on the public NIC) to the IPv4 addresses/CIDRs of the transient secret `sshAllowlist` (comma-separated, written by the network layer from `ssh_allowlist`). |

Gate mechanics (`nixos/deploy.nix`): the ruleset is the SOPS template
`sshgate.nft`, rendered by sops-nix and loaded by the **activation script**
`ssh-gate` (ordered after `setupSecrets`, not a systemd unit — this repo has
no `sops-install-secrets.service`). Re-applied at every boot and switch.
`nft` is on PATH only while the gate is on. The nft set uses `auto-merge`
(overlapping entries otherwise reject the ruleset).

- **Fail-open by design**: an empty/missing allowlist or a failed apply
  leaves port 22 open to every source (keys + fail2ban still apply).
- **Only narrows**: SSH on `wt0` (the mesh) is never gated.
- **IPv4 only**: SSH over IPv6 to the public address is dropped while on —
  connect with `ssh -4` or over the mesh.
- **Emergency exit**: `sudo nft delete table inet sshgate` reopens port 22
  immediately; also set `paas.user.sshGate = false` or the next activation
  recreates it. If the allowlist is stale and the mesh is down, use the
  rescue key or the provider console.
- Tests: `tests/ssh-gate.sh` (Docker integration on the linux-builder).

## Cluster shape

| Option | Type | Default | Purpose |
|---|---|---|---|
| `paas.kube.config` | path | `/etc/rancher/rke2/rke2.yaml` | Kubeconfig path on the node. |
| `paas.kube.addr` | str | `"192.168.2.2"` | Node service address; pinned as rke2 `node-ip`/`advertise-address` (multi-NIC VMs must not advertise the NAT address). |
| `paas.kube.serviceHost` / `serviceIp` / `servicePort` | str | `127.0.0.1` / `10.43.0.1` / `6443` | Apiserver `tls-san` entries. |
| `paas.kube.podCIDR` | str | `10.42.0.0/16` | Pod CIDR. |
| `paas.kube.podIpv6CIDR` | str | `2001:cafe:42::/56` | Pod IPv6 CIDR. |
| `paas.kube.serviceCIDR` | str | `10.43.0.0/16` | Service CIDR. |
| `paas.kube.token` | str | `""` | Cluster token. |
| `paas.kube.disableServices` | list str | `[]` | Disable bundled k8s services (e.g. `traefik`, `servicelb`). |
| `paas.kube.serverExtraArgs` | list str | `[]` | Extra rke2 server args. |
| `paas.cert-manager.version` | str | `"1.15.2"` | cert-manager chart version in the auto-applied manifest. |
| `paas.manifests` | attrsOf submodule | cert-manager + local-path | Auto-applied rke2 server manifests (`enable`, `targetDir`, `content`). |
| `paas.defaultKubeDistribConfigPath` | path | rendered | The rendered rke2 `server-config.yaml` (node-ip, cluster-domain, tls-san, oidc args). |

## Host behaviour

| Option | Type | Default | Purpose |
|---|---|---|---|
| `paas.autoRebootOnKernelChange` | bool | `true` | Reboot after activation when the generation boots a different kernel (stale kernels break kubelet subPath mounts cluster-wide). Detached systemd unit, never interrupts activation. NixOS only. |
| `paas.certs` | list path | pebble cert | Extra CA certs to trust (impure fetch). |
| `paas.aiStack.enable` | bool | `true` | Darwin only: deploy the local AI dev stack home-manager modules (litellm, claude-code). Needs `opencode_api_key`/`zai_api_key` in the darwin SOPS file; the example wrapper disables it. |
| `paas.aiStack.providerOrder` | list of `opencode`/`zai`/`alibaba` | `[ "alibaba" "opencode" "zai" ]` | Darwin only: litellm provider priority **and** enablement. First provider serves every `auto` complexity tier; the others back it via generated fallback chains in list order (rotate on weekly quota resets — demote an exhausted provider, don't remove it). An absent provider is disabled: its models, aliases and fallback edges disappear and its SOPS key is no longer required (cancelled subscription; re-add to restore). Non-empty, each provider at most once. Set in the wrapper, then `make bootstrap`. The cluster image keeps the default. |

## T3 Code

| Option | Type | Default | Purpose |
|---|---|---|---|

## Firewall notes (Contabo)

The prod firewall lists live in **two** files: `nixos/contabo.nix` (global
lists + CIDR `extraCommands`) and `nixos/contabo-master-0.nix`
(`interfaces.ens18.allowedTCPPorts`). `lib.mkForce` replaces a list;
`interfaces.<name>.*` only adds — edit both together whenever 6443 enters
or leaves the public surface. `networking.firewall.extraInputRules` is a
silent no-op with the iptables backend: use `extraCommands` ending in
`-j nixos-fw-accept`.