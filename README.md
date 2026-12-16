# Plateforme

<img src="./docs/images/logo.png" alt="plateforme-logo" width="150">

---

#### [Documentation](https://loic-roux-404.github.io/plateforme/)

#### [Original tutorial (FR)](https://github.com/esgi-lyon/paas-tutorial/blob/main/docs/index.md)

## Work environment compatibility :

| OS | Status |
| --- | --- |
| Darwin | OK |
| Linux | NO support |

## Quick start — one nix command bootstraps everything

The packaged `paas` CLI embeds the whole distribution: `nix run` it once and
it installs the [example wrapper](skeleton/) — the private repo template that
sets up your **nix-darwin control host** and drives the platform. No
plateforme checkout needed, everything runs from your flake pin.

```bash
# prerequisites: Nix with flakes, ed25519 ssh key without passphrase
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
ssh-keygen -t ed25519                 # only if ~/.ssh/id_ed25519 is missing

# 1. create your wrapper repo and install the template
mkdir secrets && cd secrets && git init
nix run github:loic-roux-404/plateforme#paas -- init .

# 2. wire your sops age recipient (derived from your ssh key) in .sops.yaml
nix shell nixpkgs#ssh-to-age -c ssh-to-age < ~/.ssh/id_ed25519.pub

# 3. set your identity (user, githubUser in flake.nix), then encrypt the skeletons
nix shell nixpkgs#sops -c sh -c '\
  cp secrets-skeleton/darwin.yaml darwin.yaml && sops encrypt -i darwin.yaml && \
  cp secrets-skeleton/local.yaml local.yaml && sops encrypt -i local.yaml'

# 4. build + switch the macOS control host
make doctor && make bootstrap
```

You get: home-manager environment (shells, git, editors, k8s/terraform
tooling), libvirt + dnsmasq + minio launchd daemons, and the dev shells.
Dummy secret values are fine for the first bootstrap — every consumer
tolerates empty strings. Real credentials: see
[Terraform project secrets](#terraform-project-secrets) below (Contabo,
Gandi, GitHub, cert-manager). `paas init` only refreshes `paas` +
`terragrunt/` — an existing wrapper never loses its values.

## Spin up, then manage your platform

Same `./paas` entrypoint for the whole life cycle. One pin — your
`flake.lock` `plateforme` input — selects the revision for the darwin
bootstrap, the NixOS image builds and the terragrunt module tree:

```bash
./paas doctor                                # OK/FAIL gates: pin, sops key, image, libvirt, minio, pebble
./paas reset                                 # one-shot: destroy → build image → cloud → network
# or step by step:
./paas build                                 # NixOS qcow2 → result/nixos.qcow2
./paas tg cloud/local apply -auto-approve    # provision the local libvirt VM
./paas tg network/local apply -auto-approve  # DNS, NixOS deploy, fetch kubeconfig
```

Day-2 management:

```bash
./paas tg network/local output -json k3s_config    # any terragrunt subcommand, any layer
make bootstrap                                     # re-switch the control host after edits
make update                                        # bump the plateforme pin (only after green bootstrap)
./paas login                                       # kubectl (Dex OIDC, the only login method; needs the paas layer)
```

Failures land per-step in `.agent/logs/` — see the `paas-debug-loop` skill.
Consumer guide: [docs/4-distribution.md](docs/4-distribution.md), template
walkthrough: [skeleton/README.md](skeleton/README.md). The `terragrunt/` tree
in THIS repo stays as the integration test bed.

## Dev: from a plateforme checkout

Build an image between available nixos configuration `contabo` and `qcow2` :

> Supported systems are `aarch64-linux`, `x86_64-linux`, `aarch64-darwin` and `x86_64-darwin`.

```bash
make bootstrap-contabo && nix build .#nixosConfigurations.default --system x86_64-linux
```

### Uninstall on Darwin:

> When builder environment not starting (no libvirtd.sock)

```bash
./result/sw/bin/darwin-uninstaller
```

## Terraform project secrets

You have to create a secrets file utilising following sops command :

```bash
sops secrets/prod.yaml
```

> **Note** : sops follow environment variables from default flake shell to encrypt files with the default `id_ed25519` ssh key.

### 1. Contabo (VPS)

**contabo_credentials** :

```yaml
contabo_credentials:
  oauth2_client_id: "client-id"
  oauth2_client_secret: "secret"
  oauth2_pass: "password!"
  oauth2_user: "mail@mail"

```

Seek for credentials in [API](https://my.contabo.com/api/details) 

**`contabo_instance` :**

```bash
cntb config set-credentials --oauth2-clientid id --oauth2-client-secret secret --oauth2-password "contabo-dashboard-pass"
cntb get instances
```

### 2. Gandi (domain)

- **`paas_base_domain`** : Order a domain on [gandi](https://www.gandi.net)
- **`gandi_token`** : Generate a Personal Access Token on [gandi organization](https://admin.gandi.net/organizations/)
- **`gandi_dnssec_public_key`** 

> **Warn :** Delete `@` record for your domain on [gandi](https://admin.gandi.net/domain/)

### 3. NetBird (mesh access)

**`netbird_api_token`** : a NetBird management API personal access token
([netbird.io](https://netbird.io) → Settings → API). Required whenever
`enable_mesh` is true (the default): it drives the mesh DNS zone, the
reverse-proxy services and the ephemeral CI setup key. The BYOP proxy token
is created by Terraform from it — no manual token step. The node and CI
setup keys are Terraform-managed too. See
[docs/5-mesh-access.md](docs/5-mesh-access.md).

### 4. Github (Authentication & users)

**`github_username`** : Your github username for registry authentication.
**`github_token`** : https://github.com/settings/tokens and create a token with scopes `repo`, `user` and `admin`.
**`github_client_id`** : Create a new OAuth App.
**`github_client_secret`** : On new OAuth App ask for a new client secret.
**`github_organization` :** : Your github organization name.
**`github_team` :** : Your github admin team id.
**`github_apps_team` :** : Your github apps team id.

### 5. Cert-manager (TLS)

**`cert_manager_email`** : a valid email to register on letsencrypt.

## Terragrunt apply

### Cloud (contabo)

```bash
make terragrunt/cloud/contabo
```

### Network

```bash
make terragrunt/network/contabo
```

### infra (k8s)

```bash
make terragrunt/paas/contabo
```

### apps

```bash
make terragrunt/apps/contabo
```

**Note** : Retrieve any config with :

```bash
make terragrunt/network/contabo 1='output -json k3s_config | yq -p json -o yaml'

```

### Install in local

Here is the command to set up the paas on a libvirt vm.

```bash
make terragrunt/cloud/local
make terragrunt/network/local
sleep 180 # wait kube boot 
make terragrunt/paas/local
make terragrunt/apps/local

```

> **Warn** : terragrunt/network/<env> edits on rke2-server trigger a long service restart.

## Github actions deployments

The Terraform module creates the required repository variables for all GitHub repos in the organization. Use them in the workflow as inputs to the custom action.

```yaml
name: Deploy to production

on:
  push:
    branches: [ main, 'ci/deploy' ]
  workflow_dispatch: {}

jobs:
  build-and-sync:
    runs-on: ubuntu-latest

    permissions:
      id-token: write
      contents: read

    steps:
      - uses: actions/checkout@v6

      - name: Get Tokens and Kubeconfig
        id: tokens
        uses: loic-roux-404/plateforme/.github/actions/setup-kube-oidc@main
        with:
          dex-url: ${{ vars.DEX_URL }}
          k8s-api-url: ${{ vars.K8S_API_URL }}
          dex-client-id: ${{ secrets.DEX_CLIENT_ID }}
          dex-client-secret: ${{ secrets.DEX_CLIENT_SECRET }}
          kube-ca: ${{ secrets.KUBE_CA }}

      # Do your build stuff
      # ...

      - name: Deploy to cluster
        run: |
          # Your deployment commands here, e.g.:
          kubectl apply -f your-deployment.yaml
```

When the Terraform module is applied, these variables are populated for each repo returned by the GitHub repos module.

Dex is the only kube login method. When `K8S_API_URL` is a `kube.mesh.` hostname, use `setup-kube-dex`: the runner joins NetBird with the temporary `NETBIRD_SETUP_KEY` repo secret, then exchanges the GitHub OIDC token at Dex. Terraform creates and rotates that ephemeral key; no static ServiceAccount token exists.

```yaml
      - name: Get Tokens and Kubeconfig over the mesh
        id: tokens
        uses: loic-roux-404/plateforme/.github/actions/setup-kube-dex@main
        with:
          netbird-setup-key: ${{ secrets.NETBIRD_SETUP_KEY }}
          netbird-version: 0.82.0
          dex-url: ${{ vars.DEX_URL }}
          k8s-api-url: ${{ vars.K8S_API_URL }}
          dex-client-id: ${{ secrets.DEX_CLIENT_ID }}
          dex-client-secret: ${{ secrets.DEX_CLIENT_SECRET }}
          kube-ca: ${{ secrets.KUBE_CA }}
```

The job needs `id-token: write` and `contents: read`. The action writes the kubeconfig (default `~/.kube/config`, override with `kubeconfig-path`) and exposes `kubeconfig-path` and `dex-token` outputs. The CI setup key is reusable, ephemeral, rotates every 12 hours on paas apply, and expires after 24 hours (see [docs/7-ci-access.md](docs/7-ci-access.md)).

## AI customisation

The macOS control host runs a local AI stack. Every client — Claude Code, VS
Code chat — talks to **one** gateway on `http://127.0.0.1:4000`, never to a provider
directly:

| Piece | File | What it does |
| --- | --- | --- |
| LiteLLM gateway | [litellm.nix](nixos-darwin/litellm.nix) | Fronts OpenCode Zen + the Z.ai GLM coding plan behind OpenAI (`/v1/chat/completions`) and Anthropic (`/v1/messages`) endpoints. The **only** proxy for provider endpoints. No auth (localhost trust). |
| Claude Code models | [claude-code.nix](nixos-darwin/claude-code.nix) | Maps the three Claude tiers onto Zen models. |
| VS Code chat models | [vscode-agent.nix](nixos-darwin/vscode-agent.nix) | Same models, `chatLanguageModels.json` format. |

The gateway is a **user LaunchAgent** (it needs the user-scoped SOPS secrets), so it
survives reboots without a login shell. Logs go to `~/Library/Logs/Litellm/`.

```bash
# restart the gateway after a rebuild
launchctl kickstart -k gui/$(id -u)/org.nix-community.home.litellm
```

### Model tiers

Claude Code exposes three aliases. They are assigned by measured behaviour, not by
vendor naming:

| Tier | Env var | Wants |
| --- | --- | --- |
| Frontier | `ANTHROPIC_DEFAULT_OPUS_MODEL` | complex planning, long reasoning — kept off the hot path via `opusplan` |
| Workhorse | `ANTHROPIC_DEFAULT_SONNET_MODEL` | daily driver for implementation work |
| Subagent / quick | `ANTHROPIC_DEFAULT_HAIKU_MODEL`, `CLAUDE_CODE_SUBAGENT_MODEL` | short commands, minimal reflection |

For subagents, **low reflection beats raw capability**: a subagent re-reads its whole
context per task, so a model that reasons for 10k tokens before answering is slower and
more expensive than a weaker model that just replies.

### Adding a model

Never guess a model's capabilities from its name — the catalog and per-model protocol
support change without notice. There are **two** catalogs and they disagree:

```bash
curl -s https://opencode.ai/zen/go/v1/models   # Go plan — what this repo can use
curl -s https://opencode.ai/zen/v1/models      # full catalog
```

A model listed only in the full catalog is usually not reachable here. Use the
`zen-model-onboarding` skill (`.agents/local-skills/zen-model-onboarding/`) — it wraps
the probes and the wiring steps:

```bash
S=.agents/local-skills/zen-model-onboarding/scripts/zen-models.py
$S configured   # catalog vs litellm.nix: missing + stale ids
$S probe        # capability matrix for every catalog id
$S gateway      # what the running gateway actually answers
```

Then wire the id into the gateway (`zenModels` / `glmModels`) and the three client
files above, and run `make bootstrap`.

### Responses-only models are not supported

Some Zen models (`muse-*`, `grok-4.x`, `gpt-*-luna`, `claude-haiku-5-5`, …) speak **only**
`/v1/responses`. LiteLLM 1.75.5 bridges Responses → chat for its own endpoint but never
chat → Responses upstream, so those models cannot be served here. There is deliberately
**no** translation layer in front of a provider: litellm is the single proxy, and a model
that cannot be expressed as a chat-completions upstream is simply not used. Pick another
id instead.

## Cheat Sheet

## Nix

See derivations of a build :

```bash
nix derivation show -r '.#nixosConfigurations.aarch64-darwin.default'
```

Filter derivations by name :

```bash
nix derivation show -r '.#nixosConfigurations.aarch64-darwin.default' | jq -r '.[] | select(.name | contains("cert-manager"))'
```

Debug flake :

```bash
nix --extra-experimental-features repl-flake repl '.#'
```

Free unused derivations :

```bash
nix-store --optimise
```

Repair nix store :

```bash
nix-store --verify --check-contents --repair
```

### Libvirt

Destroy and Undefine pool :

```bash
virsh -c qemu:///system pool-destroy libvirt-paas-nixos-pool

virsh -c qemu:///system pool-undefine libvirt-paas-nixos-pool
```

Undefine vm to avoid conflicts :

```bash
virsh -c qemu:///system destroy localhost-0

# or if its not working run :

virsh -c qemu:///system undefine --nvram localhost-0
```

Open console :

```bash
virsh -c qemu:///system console localhost-0
```

Exit with `Ctrl + ^` (Ctrl+Alt+6) or `Ctrl + ]` on linux.

> See [this SO thread](https://superuser.com/questions/637669/how-to-exit-a-virsh-console-connection#:~:text=ctrl%20%2B%20alt%20%2B%206%20(Mac)) if you keep struggling.

### Openssl

Generate a sha512crypt password :

```bash
openssl passwd -salt zizou -6 zizou420!
```

### Kubectl

Login to the cluster. `make login` prints the kubectl setup command generated by Terraform in `tf-root-paas`; Dex is the only kube login method:

```bash
make login                 # local environment
make login ENV=contabo     # production
eval "$(make login ENV=contabo)"   # apply the printed command
```

It uses `oidc_login_setup_command_ops`: the `oidc` user (`kubectl oidc-login` exec plugin against `https://dex.<paas_base_domain>`, scopes `groups` + `email`) and the `plateforme` cluster at `k3s_endpoint` (the `kube.mesh.<paas_base_domain>` hostname when it is set) with its CA. It configures and activates the `plateforme` context.

> Requires the paas layer to be applied (`make terragrunt/paas/<env>`).

See all pods :

```bash
kubectl get po -A
```

See any assets :

```bash
kubectl get all -A
```

### Release

```bash
git tag nixos-stable -f && git push --tags --force
```

### Contabo

Retrieve images :

```bash
cntb get images --imageType custom
```

Import existing image in terraform :

```bash
terraform import module.contabo.contabo_image.k3s_paas_master_image uuid
```

## Trouble shoot

#### Permissions errors on result directory in Terragrunt

```bash
chmod -fR 755 terragrunt/**/.terragrunt-cache/ && chmod -fR 755 result || true

```

#### Dns Cache

On macOS, dnsmasq starts in background, you might need to force a refresh of the dns cache :

```bash
sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder
```
