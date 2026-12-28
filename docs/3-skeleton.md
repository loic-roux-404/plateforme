# Skeleton: bootstrap the stack as a new user

The public plateforme flake builds the macOS control host (nix-darwin) and
the NixOS VM images, but takes **no secrets input**. Your secrets live in a
private wrapper repo that pins plateforme and injects your SOPS file at
build time — the [skeleton/](../skeleton/) directory in this repository is the
template for that wrapper.

Full walkthrough: [skeleton/README.md](../skeleton/README.md).

## Summary

```
your-dir/
├── plateforme/   # public clone (this repo)
└── secrets/      # copy of skeleton/, your private wrapper repo
```

1. **Create the wrapper**: `mkdir secrets && cd secrets && git init`, then
   `nix run github:loic-roux-404/plateforme#paas -- init .` (installs this
   template from the flake — no plateforme checkout needed).
2. **Age key**: `ssh-to-age < ~/.ssh/id_ed25519.pub` → put the recipient in
   `secrets/.sops.yaml`.
3. **Identity**: set `user` / `githubUser` in `secrets/flake.nix`.
4. **Secrets**: `cp secrets-skeleton/darwin.yaml . && sops encrypt -i
   darwin.yaml` (dummy values bootstrap fine; the AI stack is disabled by
   default — see the README to re-enable it).
5. **macOS host**: `make bootstrap` in `secrets/`.
6. **Deploy from the wrapper**: `nix run github:loic-roux-404/plateforme#paas -- doctor`,
   `… -- build`, then `… -- tg cloud/local` → `network/local` → `paas/local` → `apps/local`,
   and `… -- login` (kubectl via Dex). See [4-distribution.md](4-distribution.md)
   for the full `paas` reference and the pin/override contract.

## Why a wrapper repo

- Secrets stay private: plateforme is the public product, the wrapper is the
  only place ciphertext lives. One commit there rotates a secret — no
  plateforme change.
- The pin (`flake.lock`) is your last-known-good bootstrap; `make update`
  bumps it only after a green `make bootstrap`.
- `PLATFORM_DIR=../plateforme make bootstrap` validates a plateforme working
  tree through the wrapper before you bump the pin.

## T3 Code topology (contabo only)

The template ships one unit beyond the four layers: `terragrunt/t3/contabo`,
which declares the T3 Code environment topology — the node worker, your
desktop, and the bidirectional peer links between them — as
`t3_peer_link` resources (`tf-modules-nix/t3-environments`, whose
[terraform.tfvars.example](../tf-modules-nix/t3-environments/terraform.tfvars.example)
documents every input). It is applied **from the desktop**, because the
desktop's own T3 server is one of the two environments:

```bash
nix run github:loic-roux-404/plateforme#paas -- t3 apply contabo
```

Two keys in the wrapper `prod.yaml`: `t3_desktop_token` (a bearer session
issued ON the desktop, once a year) and `t3_desktop_name` (the desktop's T3
environment name) — mint commands in
[9-ai-environment.md](9-ai-environment.md#declarative-topology-terraform-provider).
The node needs no operator step: its bearer session is issued by the node's
Nix activation and read from the network layer's `t3_terraform_token` output.

`inbound_ceilings` in the unit's `env.hcl` is the acceptance allowlist: a peer
absent from it, or asking for more access than its ceiling, is refused at plan
time. CI never applies this unit (a runner cannot reach your desktop's
server). Full reference: [9-ai-environment.md](9-ai-environment.md).

## Validate the template

`skeleton/test.sh` reproduces a fresh user (throwaway age key, dummy secrets)
and builds the darwin closure — no switch, safe to run anytime:

```bash
nix shell nixpkgs#sops nixpkgs#age -c ./skeleton/test.sh
```
