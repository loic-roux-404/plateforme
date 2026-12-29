# Distribution: consuming plateforme from a wrapper repo

plateforme is the product: nix flake, terraform modules, docs, agent
definitions, and the `skeleton/` template. All deployment orchestration lives
in a **private wrapper repo** (values + secrets only) initialized from
[skeleton/](../skeleton/). The wrapper drives everything through the `paas`
flake app: `nix run github:loic-roux-404/plateforme#paas -- <cmd>` — no script
copy is installed into the wrapper.

## Initialize a wrapper

```bash
mkdir my-wrapper && cd my-wrapper && git init
nix run github:loic-roux-404/plateforme#paas -- init .
```

`paas init` installs the packaged `skeleton/` template: the terragrunt
**structure** (terragrunt.hcl, dependencies.hcl, root.hcl) and the CD
workflows (`.github/workflows/terraform-apply.yml`) are refreshed on
every run; `env.hcl` is operator data — installed only when absent, drift
reported but never clobbered; everything else (flake.nix, Makefile,
.sops.yaml, skeletons) only when absent. Any legacy `./paas` script copy is
removed — the flake app is the only entrypoint. Terraform state
(`terragrunt/.terragrunt/`) is never touched.
Then follow [skeleton/README.md](../skeleton/README.md) steps 2-5 (age
recipient, identity, encrypted `darwin.yaml`/`local.yaml`, `make bootstrap`).

Wrapper layout after init:

```
├── flake.nix / flake.lock   # pin: the `plateforme` input drives EVERYTHING
├── Makefile                 # bootstrap / update / doctor + nix-run paas delegation (build, reset, tg, login)
├── terragrunt/              # units: {cloud,network,paas,apps}/{local,contabo}
                            #   + t3/contabo (T3 topology, desktop-only)
├── local.yaml / prod.yaml / darwin.yaml    # SOPS secrets (authored here)
├── result/                  # generated: built qcow2
└── .terragrunt/             # generated: state + module cache
```

## Pin / override contract

One lock (`flake.lock`, input `plateforme`) selects the plateforme revision
for the darwin bootstrap, the nix image builds, AND the terragrunt module
tree. Terraform fetches the modules itself — no local clone step.

| `PLATFORM_DIR` | nix ref | terragrunt source |
|---|---|---|
| unset (default) | `github:loic-roux-404/plateforme/<rev>` | `git::https://github.com/loic-roux-404/plateforme.git//<module>?ref=<rev>` |
| `/path/to/plateforme` | `path:/path/to/plateforme` | that working tree (local-path source) |

`paas` exports the pin as env vars (`PLATEFORME_REV`, `PLATEFORME_REF`) which
`terragrunt/root.hcl` reads — running terragrunt directly? Export them first
(the header comment in `root.hcl` shows the jq one-liner).

`make update` bumps the pin **and then syncs the golden-source templates**
(`make sync`): it runs `nix run github:loic-roux-404/plateforme/<new rev>#paas -- init`
against the wrapper, so the terragrunt structure and CD workflows always match the pin. Existing `env.hcl` files are preserved
(drift is printed for a hand merge); state is never touched. With
`PLATFORM_DIR` set, `make sync` uses that checkout's `skeleton/` working tree
instead. Bump only after a green `make bootstrap` + `paas reset`. `path:`
flakes see only **git-tracked** files — `git add` new plateforme files before
pointing `PLATFORM_DIR` at a working tree.

## `paas` reference

Run every command as `nix run github:loic-roux-404/plateforme#paas -- <cmd>`
from the wrapper dir (the Makefile wraps this with the locked rev):

```
paas build [TARGET]     # NixOS qcow2 → result/nixos.qcow2
                        #   TARGET: initial (default) | deploy | initial-contabo | deploy-contabo
paas tg <layer> [args]  # terragrunt in terragrunt/<layer>, inside the plateforme
                        #   devShell (terraform, terragrunt, sops, SOPS_AGE_KEY)
                        #   e.g. paas tg cloud/local apply -auto-approve
paas doctor             # OK/FAIL gates (pin, sops key, image pin marker, libvirt,
                        #   dnsmasq, minio, pebble); non-zero exit on any FAIL
paas reset              # destroy cloud → build initial → cloud → network (bootstrap,
                        #   no apiserver oidc), then paas → network (oidc on) when the
                        #   paas unit exists; step logs in .agent/logs/<ts>-<step>.log
paas login [env]        # kubectl OIDC setup from the paas layer output (Dex only;
                        #   env ∈ local|contabo, default local)
paas ssh [env] [args]   # ssh admin@<node_ip> from the cloud/<env> state
paas t3 apply [env]     # reconcile the T3 topology (desktop <-> node) from
                        #   terragrunt/t3/<env>; run ON the desktop (env: contabo)
paas down [env] [--yes] # destroy t3 → apps → paas → network → cloud, drop the built
                        #   image + terragrunt caches, nix store gc (non-local needs --yes)
paas init <dest>        # install/refresh terragrunt/ + template (removes legacy ./paas)
```

Makefile equivalents (same pin contract): `make build`, `make reset`,
`make doctor`, `make tg LAYER=cloud/local ARGS='apply -auto-approve'`.

All four layers are wired for both environments (`local`, `contabo`). One
more unit exists for `contabo` only: `t3/contabo` (T3 Code topology,
desktop-only). CI pins it out of every apply — its two environments are the
node worker and the desktop's own server — so it is applied from the
desktop with `paas t3 apply contabo`. It needs two wrapper SOPS keys
(`prod.yaml`): `t3_desktop_token` and `t3_desktop_name`; the node's session
is issued by the node's Nix activation and read from the network layer.

## Deploy loop

```bash
nix run ../#paas -- doctor
nix run ../#paas -- reset                     # or step by step: build → tg cloud/local → tg network/local → tg paas/local
nix run ../#paas -- login                     # kubectl via Dex OIDC
nix run ../#paas -- tg network/local output -json k3s_config    # kubeconfig
```

Failures: see the `paas-debug-loop` skill (per-layer gates, bounded-retry
protocol, `CLICK NEEDED:` browser fallback). Logs land in `.agent/logs/`.

## Contabo / production

Same contract, different inputs: the `{cloud,network,paas,apps}/contabo` units
(env name `prod`), `prod.yaml` secrets, x86 targets (`initial-contabo` /
`deploy-contabo`, need the linux-builder VM — see AGENTS.md "Linux builder VM
networking"). Prod state lives in the Contabo S3 bucket `plateforme-tfstate`
(bootstrapped by the local-backend `cloud/state` unit); the on-disk
`terragrunt/.terragrunt/prod/` copies are pre-migration backups. Migration
runbook and CI secret contract: [State & CD](12-state-cd.md).

```bash
nix run github:loic-roux-404/plateforme#paas -- tg apps/contabo apply -auto-approve
nix run github:loic-roux-404/plateforme#paas -- tg apps/contabo output -json litellm_master_key
nix run github:loic-roux-404/plateforme#paas -- login contabo
```
