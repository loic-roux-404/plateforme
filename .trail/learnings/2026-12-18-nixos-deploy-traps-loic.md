---
title: "NixOS deploy traps: reboot inhibitors, cluster-domain, firewall backend, sops activation ordering"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-0aa5ad6c
scope: repo
status: active
src: agent
touches:
  - nixos/deploy.nix
  - nixos/contabo.nix
  - tf-modules-nix/deploy/main.tf
---

## Decided

- `tf-modules-nix/deploy` auto-handles switchInhibitors failures with boot + reboot + wait-for-ssh + confirming no-op switch; expect ~5 min node downtime the first time such a generation lands in an env.
- Firewall rules use `networking.firewall.extraCommands` (iptables syntax), never `extraInputRules`.
- Activation scripts order with `lib.stringAfter [ "setupSecrets" ]`; `sops-install-secrets.service` does not exist here.

## Watch out

**`cluster-domain` must stay explicit in the rendered rke2 config**: the initial image boots rke2 with `cluster-domain: <dns.name>`; if the deploy template omits it the apiserver falls back to `cluster.local` while kube-controller-manager keeps minting tokens with `svc.<dns.name>` → `invalid bearer token` for every pod (CNI sandboxes stuck `ContainerCreating`).

**NixOS deploy may need a reboot (switchInhibitors)**: some generation changes refuse a live `switch-to-configuration` — e.g. dbus→broker (nixpkgs 26.11) fails the pre-switch `switchInhibitors` check. The deploy module retries via `nixos-rebuild boot` + remote reboot + wait-for-ssh + a confirming no-op switch. Single-node cluster down ~5 min; the local env will hit the same dbus cutover as contabo did.

**`networking.firewall.extraInputRules` is a silent no-op with the iptables backend**: this repo runs iptables-nft (`networking.nftables.enable` stays false), and `extraInputRules` is only honoured by the nftables backend. Express rules with `networking.firewall.extraCommands` in iptables syntax and end them with `-j nixos-fw-accept` so they land before the final refuse rule — `nixos/contabo.nix` does this for the pod/service CIDR access to 6443 and 10250.

**`sops-install-secrets.service` does not exist in this repo**: `sops.useSystemdActivation` is false, so secrets are installed by the activation scripts `setupSecrets` / `setupSecretsForUsers`, re-run at every boot and every `nixos-rebuild switch`. Never put that unit name in `After=`/`Requires=` or `login.systemdDependencies` (a `Requires=` on a missing unit fails the transaction); the SSH gate uses `lib.stringAfter [ "setupSecrets" ]`.

In the code: `nixos/deploy.nix` (rke2 template, activation ordering), `nixos/contabo.nix` (extraCommands), `tf-modules-nix/deploy` (reboot fallback).