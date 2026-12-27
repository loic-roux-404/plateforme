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

## Validate the template

`skeleton/test.sh` reproduces a fresh user (throwaway age key, dummy secrets)
and builds the darwin closure — no switch, safe to run anytime:

```bash
nix shell nixpkgs#sops nixpkgs#age -c ./skeleton/test.sh
```
