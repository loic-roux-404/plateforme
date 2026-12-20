---
title: "Local cluster debugging: phased OIDC authn, DNS caches, CoreDNS deadlock, pebble ACME while the Mac is a mesh peer"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-6bb2f313
scope: repo
status: active
src: agent
touches:
  - nixos/deploy.nix
  - nixos/pebble-root-ca.pem
  - nixos-darwin/configuration.nix
  - tf-modules-k8s/internal-ca/main.tf
---

## Decided

- Fresh local clusters phase the apiserver OIDC authn: `paas reset` deploys network with the `deploy-bootstrap` flake attr (flag off), applies paas, then re-deploys `deploy` — never enable `paas.kube.apiserverOidcAuthn` before dex exists.
- pebble's VA resolves through dnsmasq (`-dnsserver 127.0.0.1:53`), bypassing NetBird's scoped-resolver precedence on the Mac.

## Watch out

**Fresh local cluster: apiserver structured authn must be phased**: `paas.kube.apiserverOidcAuthn` wires `--authentication-config` to `https://dex.<domain>`. On a fresh node dex does not exist yet and a failing OIDC authenticator rejects ALL pod service-account tokens (rke2-canal CrashLoop, `error getting ClusterInformation: unauthorized`, node NotReady). The rke2 restart trigger in `nixos/deploy.nix` reloads the apiserver on the second deploy. Local also embeds the pebble root CA (`nixos/pebble-root-ca.pem`) into the jwt issuer `certificateAuthority`; refresh it after a pebble CA rotation:

```bash
curl -sk https://192.168.2.1:15000/roots/0 > nixos/pebble-root-ca.pem
```

**CoreDNS rollout deadlock on the single node**: the internal-ca CoreDNS ConfigMap change rolls the deployment; the new pod stays `Pending` (required pod anti-affinity, one node) while the old pod hangs `Terminating` (health-plugin lameduck loop). Cluster DNS then refuses connections and every ACME http-01 self-check times out. Fix: `kubectl delete pod -n kube-system <old-coredns-pod> --force --grace-period=0`; the replacement schedules and the challenges clear on their next retry.

**Local ACME issuance fails while the Mac is a mesh peer**: pebble runs on the Mac, and NetBird private DNS resolves `*.mesh.kube.test` to the proxy IP — so pebble's http-01 validation hits the reverse proxy (502, or another app's HTML) instead of the ingress solver and every challenge goes `invalid`. The in-cluster self-check still passes (CoreDNS rewrite), which makes it look like a solver bug. Permanent fix (coded): the pebble LaunchDaemon passes `-dnsserver 127.0.0.1:53` — the VA resolves through dnsmasq (whose `address=/kube.test/<kube.addr>` wildcard already answers with the ingress IP); needs `make bootstrap` to activate. Until then, or to recover a failed issuance: temporarily pin the mesh hostnames to the ingress IP in `/etc/hosts`, clear the backoff, wait for Ready, remove the pins:

```bash
kubectl patch certificate <cert> -n netbird --subresource=status --type=merge -p '{"status":{"lastFailureTime":null}}'
# then delete the invalid Order
```

Prod Let's Encrypt validators are public and unaffected — but mesh SANs still need public resolution there.

**Small local-env traps**: after `make bootstrap` the `result/` folder is owned by root — delete it or `chown` to `$USER` (Terragrunt cache permission denied). After recreating VMs, clear Chrome DNS cache at `chrome://net-internals/#dns` or use different `dex_hostname`/`paas_hostname` per environment. `terragrunt/network/<env>` changes trigger a long RKE2 service restart.

In the code: `nixos/deploy.nix` (rke2 restart trigger), `nixos/pebble-root-ca.pem`, `nixos-darwin/configuration.nix` (pebble `-dnsserver`), `tf-modules-k8s/internal-ca` (CoreDNS patch), `skeleton/` (`paas reset` phasing).