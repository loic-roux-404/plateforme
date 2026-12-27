# Install

This PaaS runs a single-node [RKE2](https://docs.rke2.io/) Kubernetes cluster on
either a **Contabo VPS** (production) or a **local libvirt VM** (development,
driven from a macOS control host).

The stack: [NixOS](https://nixos.org/) immutable images, Terraform/Terragrunt
provisioning in 4 layers (cloud → network → paas → apps), SOPS + age secrets,
[Dex](https://dexidp.io/) for kube login, NetBird for admin access,
cert-manager TLS, Longhorn storage.

## Install steps

1. Bootstrap the macOS control host and your private wrapper repo:
   [README quick start](https://github.com/loic-roux-404/plateforme/blob/main/README.md)
   (one `nix run` command), then [3. Example wrapper](3-example.md).
2. Deploy from the wrapper: `nix run github:loic-roux-404/plateforme#paas -- doctor`
   → `… -- build` → `… -- tg cloud/local` → `network/local` → `paas/local` → `apps/local`.
   Full contract: [4. Distribution](4-distribution.md).
3. Log in: `nix run github:loic-roux-404/plateforme#paas -- login` — Dex OIDC,
   the only kube login method.

SSH to the node uses the `admin` user and your operator key; public SSH can be
narrowed by the SSH gate ([6. Nix options](6-nix-options.md)).
