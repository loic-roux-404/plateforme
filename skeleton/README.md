# Skeleton wrapper: bootstrap the plateforme stack on your Mac

This directory is a **template of the private wrapper repo** that drives the
whole stack. The public [plateforme](https://github.com/loic-roux-404/plateforme)
flake builds the macOS control host (nix-darwin) and the NixOS VM images, but
takes **no secrets input** — your secrets live in a private repo shaped like
this one, which pins plateforme and injects the real SOPS file at build time.

Copy this directory out to its own **private** git repo, never commit it back
with real values.

## Layout

```
├── flake.nix               # wrapper: pin plateforme + inject darwin.yaml + your identity
├── Makefile                # bootstrap / update / doctor
├── paas                    # deployment entrypoint: fetch / build / tg / doctor / reset / init
├── terragrunt/             # {cloud,network,paas,apps} × {local,contabo} units
                            #   + t3/contabo (T3 topology, applied from the desktop)
├── .sops.yaml              # creation rules — YOUR age recipient
├── secrets-skeleton/       # plaintext skeletons; you encrypt copies of these
│   ├── darwin.yaml         # macOS home-manager secrets
│   └── local.yaml          # local libvirt env secrets
└── test.sh                 # one-shot validation (throwaway key, no switch)
```

Generated at runtime (gitignored): `result/` (built qcow2), `.terragrunt/`
(state + module cache), `.agent/logs/` (reset step logs). Terraform fetches
the plateforme modules itself from GitHub — no local clone step.

## 0. Prerequisites

- macOS, Apple Silicon (Intel: use `VARIANT=builder-x86` everywhere)
- [Nix with flakes](https://install.determinate.systems/nix) (`curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh`)
- An **ed25519 SSH key without passphrase** at `~/.ssh/id_ed25519`
  (`ssh-keygen -t ed25519` if you have none)
- No plateforme checkout needed — everything below runs from the flake

## 1. Create your wrapper repo

```bash
cd your-dir
mkdir secrets && cd secrets && git init
# from the flake — no plateforme checkout needed:
nix run github:loic-roux-404/plateforme#paas -- init .
# (dev override: nix run path:/path/to/plateforme#paas -- init .)
```

## 2. Derive your age key and wire the recipient

```bash
# nix shell for the tools if needed: nix shell nixpkgs#ssh-to-age
ssh-to-age < ~/.ssh/id_ed25519.pub      # public recipient — goes in .sops.yaml
```

Put that string in `.sops.yaml` in place of `__YOUR_AGE_RECIPIENT__`.

## 3. Set your identity

Edit the `let` block at the top of `flake.nix`: `user` (your macOS short
name, `whoami`) and `githubUser` (your GitHub login).

## 4. Encrypt the secrets skeletons

```bash
cp secrets-skeleton/darwin.yaml darwin.yaml
sops encrypt -i darwin.yaml
# for the local libvirt env (step 7), also:
cp secrets-skeleton/local.yaml local.yaml
sops encrypt -i local.yaml
```

Dummy values are fine for a first bootstrap — every consumer tolerates empty
strings. Fill real ones later with `sops darwin.yaml` (never plaintext).

## 5. Bootstrap the macOS host

```bash
make doctor      # proves your key opens darwin.yaml
make bootstrap   # build + darwin-rebuild switch (sudo)
```

You get: home-manager environment (shells, git, editors, k8s/terraform
tooling), libvirt + dnsmasq + minio launchd daemons, and the dev shells.

Dev loop against a local plateforme checkout:

```bash
PLATFORM_DIR=../plateforme make bootstrap   # builds the working tree
make update                                  # bump pin + sync templates (after green bootstrap)
```

## 6. Deploy from the wrapper — no plateforme checkout needed

The wrapper drives everything through the paas flake app —
`nix run github:loic-roux-404/plateforme#paas -- <cmd>` — or the Makefile,
which wraps it with the locked pin. No `paas` script copy lives in the
wrapper. One pin
(your `flake.lock` `plateforme` input) selects the plateforme revision for
the nix builds and the terragrunt module tree:

- `PLATFORM_DIR` unset (default): nix builds use `github:loic-roux-404/plateforme/<rev>`,
  terragrunt sources `git::https://github.com/loic-roux-404/plateforme.git//<module>?ref=<rev>`
  (terraform fetches the modules itself)
- `PLATFORM_DIR=/path/to/plateforme`: everything uses that working tree
  (new files must be `git add`-ed — path flakes see only tracked files)

```bash
nix run ../#paas -- doctor                  # gates: pin, sops key, image, libvirt, minio, pebble
nix run ../#paas -- build                   # result/nixos.qcow2 (initial image)
nix run ../#paas -- tg cloud/local apply -auto-approve     # provision the local VM
nix run ../#paas -- tg network/local apply -auto-approve   # DNS, Nix deploy, fetch kubeconfig
nix run ../#paas -- tg paas/local apply -auto-approve      # platform: cert-manager, dex, longhorn, mesh
nix run ../#paas -- tg apps/local apply -auto-approve      # apps (enable flags in the unit's env.hcl)
nix run ../#paas -- login                   # kubectl via Dex OIDC (needs the paas layer)
nix run ../#paas -- t3 apply contabo        # T3 topology desktop <-> node (contabo; run ON the desktop)
nix run ../#paas -- reset                   # one-shot: destroy → build → cloud → network → paas (logs in .agent/logs/)
nix run ../#paas -- down                    # full teardown: destroy apps → paas → network → cloud,
                                            # drop result/ + terragrunt caches, nix store gc
# Makefile equivalents (same pin contract):
make doctor && make build && make reset && make down
make tg LAYER=cloud/local ARGS='apply -auto-approve'
```

The paas/apps layers and `paas login` (kubectl via Dex OIDC) use the same
`paas tg <layer>` shape. Any terragrunt subcommand works:
`nix run github:loic-roux-404/plateforme#paas -- tg network/local output -json k3s_config`.

Existing wrapper repo predating the template?
`nix run github:loic-roux-404/plateforme#paas -- init <dest>` installs
`terragrunt/` + the template and removes any legacy `./paas` copy.

## 8. Re-enable the AI stack (optional)

The template flake sets `paas.aiStack.enable = false` — the litellm gateway,
claude-code otherwise needs `opencode_api_key` /
`zai_api_key` in darwin.yaml. To enable: delete that line in `flake.nix`,
uncomment the two keys in the skeleton, re-encrypt, `make bootstrap`.

## Validate the template itself

```bash
./test.sh   # throwaway age key + dummy secrets; builds, never switches
```
