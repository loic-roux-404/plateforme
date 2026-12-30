# AGENTS.md

This file provides guidance to AI coding agents working in this repository.

## Project Overview

This is a **Kubernetes PaaS (Platform as a Service)** infrastructure project that deploys a single-node RKE2 cluster on either:
- **Contabo VPS** (production)
- **Local libvirt VM** (development/testing)

The stack uses:
- **NixOS** for immutable infrastructure and VM image building
- **Terraform/Terragrunt** for infrastructure provisioning and Kubernetes app deployment
- **SOPS + age** for secrets management (bootstrap secrets)
- **OpenBao** for in-cluster credential storage (paas + apps service credentials, UI rotation)
- **RKE2** as the Kubernetes distribution
- **Dex** for authentication (kube login + Windmill SSO) and **NetBird** for network access (the only gate on the admin UIs)
- **cert-manager** for TLS certificates
- **Longhorn** for persistent storage

Beyond the cluster itself, the **macOS host (nix-darwin)** used to set up and operate the PaaS is also configured in this repo:
- **home-manager** environment config (shells, git, editors, tools)
- **AI development stack** (Claude Code) — all routed through the local LiteLLM gateway at `http://127.0.0.1:4000` (`nixos-darwin/litellm.nix`), which fronts OpenCode Zen and the Z.ai GLM coding plan behind OpenAI- and Anthropic-compatible endpoints

## Repository Structure

```
├── .github/actions/setup-kube-dex/ # CI NetBird join + Dex kubeconfig (ephemeral setup key)
├── flake.nix                 # Nix flake: system configs, dev shells, packages
├── Makefile                  # Build orchestration (nix, terragrunt)
├── root.hcl                  # Terragrunt root config (state backend, inputs)
├── nixos/                    # NixOS system configurations
│   ├── configuration.nix     # Base NixOS config (kernel, network, RKE2)
│   ├── deploy.nix            # Deployment config (SOPS secrets, RKE2 templates, SSH gate)
│   ├── contabo.nix           # Contabo-specific settings
│   ├── contabo-master-0.nix  # Contabo master node settings
│   ├── qcow-compressed.nix   # QCOW2 image build config
│   └── docker.nix            # Docker container config
├── nixos-darwin/             # macOS (nix-darwin) control host configs
│   ├── configuration.nix     # Base darwin config (libvirt, dnsmasq, shells)
│   ├── configuration-x86.nix # x86_64 linux-builder config
│   ├── home-manager.nix      # Home-manager env config (shells, git, editors, tools)
│   ├── litellm.nix           # Local LiteLLM LLM gateway LaunchAgent (OpenCode Zen + Z.ai GLM)
│   └── user-default.nix      # Default user settings (homebrew, shell)
├── nixos-options/            # Custom NixOS option definitions (paas.*)
├── tests/                    # Shell tests for the node scripts
│   └── ssh-gate.sh           #   SSH gate ruleset: docker integration on the linux-builder
├── nix-lib/                  # Nix library functions
│   └── mkDarwinSystem.nix    # Darwin system builder (takes secretsSopsFile param)
├── home-common/              # Shared home-manager module (bash/.bashrc/.inputrc, git,
│                             #   gpg, direnv, rtk, common packages): darwin + NixOS node
├── sops-defaults/            # Example encrypted sops file (placeholders) so
│   └── darwin.yaml           #   standalone k3s-paas darwin eval/build works
├── secrets/                  # GITIGNORED real dir (nested clone of org-404/secrets):
│                              #   the private wrapper repo — authoring copy for
│                              #   secrets + wrapper flake (bootstrap)
├── nixpkgs/paas-cli.nix      # paas CLI + skeleton wrapper template (packaged)
├── tf-modules-cloud/         # Terraform modules for cloud providers
│   ├── contabo/              # Contabo VPS module
│   ├── gandi/                # Gandi DNS module
│   ├── libvirt/              # Local libvirt module
│   ├── k3s-get-config/       # Fetch kubeconfig from node
│   └── tailscale/            # Tailscale VPN module
├── tf-modules-k8s/           # Terraform modules for Kubernetes platform
│   ├── cert-manager/         # TLS certificate management
│   ├── cluster-infos/        # Cluster info discovery
│   ├── dex/                  # OIDC authentication
│   ├── internal-ca/          # Internal CA for local dev
│   ├── longhorn/             # Persistent storage
│   ├── netbird/              # NetBird account config (zone, ops group, CI key, proxy services) + proxy pod
│   ├── netbird-proxy/        # BYOP NetBird reverse proxy pod (nested in netbird/)
│   ├── openbao/              # OpenBao server (Helm): in-cluster credential store for paas + apps
│   ├── openbao-credentials/  # Credential authority: seed/generate KV entries, write-once + UI rotation
│   ├── metrics-server/       # Metrics server
│   └── pinniped/             # (empty, placeholder)
├── tf-modules-nix/           # Terraform modules for Nix deployment
│   ├── deploy/               # NixOS deployment via SOPS + SSH
│   ├── t3-environments/      # T3 Code environment topology + bidirectional links (terraform-provider-t3, orchestration API)
│   └── t3-projects/          # Org repositories as T3 projects on every environment (nested in t3-environments; github_orgs list gates it)
├── tf-modules-services/      # Terraform modules for applications
│   ├── litellm/              # Shared LLM gateway (mesh-only, nix-built image, GHCR latest)
│   ├── minio/                # (empty, placeholder)
│   ├── mongodb/              # MongoDB database
│   ├── n8n/                  # n8n workflow automation
│   ├── openbao-config/       # Credential view contents (apps layer): entries from layer outputs, Dex OIDC ops login
│   ├── postgres/             # PostgreSQL database
│   ├── supabase/             # Supabase backend-as-a-service
│   ├── supabase-config/      # Supabase runtime settings via REST (Dex OIDC, buckets, pgvector)
│   ├── valkey/               # Valkey (Redis fork) cache
│   └── windmill/             # Windmill code-first workflows and apps
├── tf-providers/t3/          # terraform-provider-t3: peer links over HTTP mint + WS RPC (Go, nix-built, dev_overrides)
├── tf-modules-github/        # Terraform modules for GitHub
│   ├── repos-config/         # Repository secrets/variables
│   └── team/                 # Team management
├── tf-modules-monitoring/    # Observability (paas layer)
│   ├── discord/              # Discord alerts channel + webhook (bot token + operator's server ID)
│   ├── grafana/              # (empty placeholder: no Grafana in the chosen stack)
│   ├── loki/                 # (empty placeholder: no Loki in the chosen stack)
│   └── victoria/             # VictoriaMetrics + VictoriaLogs, vmagent/vlagent, vmalert -> Alertmanager, Perses dashboards
├── tf-root-*/                # Terraform root modules (composition layer)
│   ├── tf-root-network/      # Network layer composition
│   ├── tf-root-paas/         # PaaS layer composition
│   └── tf-root-apps/         # Apps layer composition
├── skeleton/                  # GOLDEN SOURCE of the private wrapper repo:
│                              #   `paas` flake-app source + .github/workflows (CD)
│                              #   + terragrunt/ unit templates
│                              #   (cloud/network/paas/apps × local/contabo, t3/contabo).
│                              #   `paas init` installs it; wrapper `make
│                              #   update` re-syncs it from the locked pin
│                              #   (env.hcl preserved — operator data)
└── docs/                     # MkDocs documentation
    ├── 5-mesh-access.md      #   NetBird admin access (reverse-proxy direction)
    ├── 6-nix-options.md      #   paas.* NixOS options reference (mesh enrolment, SSH gate)
    └── 7-ci-access.md        #   CI cluster access (setup key, setup-kube-dex)
```

## Build & Development Commands

### Mandatory Self-Review Before Every Command

Before ANY command:

1. **Check Execution History**
  - Review last 3 commands
  - Flag same command (tool + args) 2+ times
  - Flagged: propose alternative, no retry

2. **Run Self-Critique Checklist**
Answer explicitly:
  - "What did I try in last iteration?"
  - "How is this approach different?"
  - "What evidence this works when previous failed?"
  - "Making progress or just retrying?"

3. **Document in Scratchpad**
Write to `.agent/scratchpad.md`:
Iteration {N} - {timestamp}
  - Attempted: {command}
  - Result: {success/failure + error}
  - Similarity to previous: {unique/similar/identical}
  - Next approach: {must be different if similar/identical}

4. **Termination Conditions**

Stop + escalate if:
- Same command run 3 times without success
- 3 consecutive iterations >90% similar output
- No measurable progress in last 5 iterations
- Token count >80% of limit without completion

### Nix / NixOS

```bash
# Enter dev shell (includes terraform, terragrunt, sops, kubectl, helm)
nix develop

# Build NixOS qcow2 image for local libvirt
nix build .#nixosConfigurations.default --system aarch64-linux

# Build for x86_64 (Contabo)
nix build .#nixosConfigurations.default --system x86_64-linux

# Build and switch darwin configuration (delegates to ../secrets wrapper —
# real darwin.yaml + sibling working-tree override; see Secrets conventions)
make bootstrap          # aarch64-darwin mac os platform

# Build specific image formats
nix build .#nixosConfigurations.initial        # initial libvirt image
nix build .#nixosConfigurations.deploy         # deploy libvirt image
nix build .#nixosConfigurations.initial-contabo  # initial contabo image
nix build .#nixosConfigurations.deploy-contabo   # deploy contabo image
```

### Tests

```bash
# Public SSH gate (sops template `sshgate.nft`, nixos/deploy.nix): Docker
# integration on the linux-builder daemon. The ruleset is read from the NixOS
# configuration and rendered like sops-nix: allowed address connects, any other
# is dropped, an invalid, one-per-line or empty list never loads, clear reopens.
tests/ssh-gate.sh

# Service module ingress modes (mock providers, no cluster). Run from a scratch
# copy: terraform init writes a lock file the module directories do not track.
cp -R tf-modules-services /tmp/paas-tf-modules-services
terraform -chdir=/tmp/paas-tf-modules-services/n8n init -backend=false && terraform -chdir=/tmp/paas-tf-modules-services/n8n test
terraform -chdir=/tmp/paas-tf-modules-services/supabase init -backend=false && terraform -chdir=/tmp/paas-tf-modules-services/supabase test

# Observability module gates (mock providers): one stack release for metrics +
# logs + agents, the fixed VictoriaLogs ClusterIP, the label-based scrape
# convention, the LogsQL vmalert, and Discord only when alert_discord_webhook_url is set.
cp -R tf-modules-monitoring /tmp/paas-tf-modules-monitoring
terraform -chdir=/tmp/paas-tf-modules-monitoring/victoria init -backend=false && terraform -chdir=/tmp/paas-tf-modules-monitoring/victoria test

# Paas root gates (mock providers, no cluster or GitHub org): enable_mesh must
# be true, the operator class is mandatory (no allowlist fallback), and the CI setup
# key needs only the NetBird token. Same scratch-copy rule, plus the sibling
# modules the root sources.
mkdir -p /tmp/paas-tf-root/tf-modules-cloud && cp -R tf-root-paas tf-modules-k8s tf-modules-github tf-modules-monitoring /tmp/paas-tf-root/ && cp -R tf-modules-cloud/contabo-s3 /tmp/paas-tf-root/tf-modules-cloud/
terraform -chdir=/tmp/paas-tf-root/tf-root-paas init -backend=false && terraform -chdir=/tmp/paas-tf-root/tf-root-paas test

# NetBird module gates (mock providers): NetBird-Only services, access-group
# classes (all/ops_ci/ops), mesh DNS records, CI key, disabled creates nothing.
# Same scratch-copy rule; the module nests netbird-proxy.
mkdir -p /tmp/paas-netbird-mod && cp -R tf-modules-k8s/netbird tf-modules-k8s/netbird-proxy /tmp/paas-netbird-mod/
terraform -chdir=/tmp/paas-netbird-mod/netbird init -backend=false && terraform -chdir=/tmp/paas-netbird-mod/netbird test

# T3 provider + environments module. Unit tests: nix build .#t3-provider
# (fake-server Go suite). Integration: tests/t3-provider.sh (two throwaway
# t3 serve instances, real apply/idempotent plan/destroy; needs nix+t3+terraform).
# Node bearer-session activation (fake t3/runuser, no root):
tests/t3-terraform-session.sh
# Module plan-level tests (mock provider; dev_overrides from the devShell):
mkdir -p /tmp/paas-t3-env/tf-modules-nix && cp -R tf-modules-nix/t3-environments tf-modules-nix/t3-projects /tmp/paas-t3-env/tf-modules-nix/
terraform -chdir=/tmp/paas-t3-env/tf-modules-nix/t3-environments init -backend=false && terraform -chdir=/tmp/paas-t3-env/tf-modules-nix/t3-environments test
terraform -chdir=/tmp/paas-t3-env/tf-modules-nix/t3-projects init -backend=false && terraform -chdir=/tmp/paas-t3-env/tf-modules-nix/t3-projects test
```

### Terragrunt (4-layer apply sequence)

> **Wrapper-only (2026-12)**: ALL deployment runs from the **private wrapper
> repo** (`./secrets`) via the `paas` flake app
> (`nix run github:loic-roux-404/plateforme#paas -- <cmd>`; no script copy in
> the wrapper), pinned by the wrapper `flake.lock`.
> Unit templates live in `skeleton/terragrunt/` (golden source, local + contabo);
> `paas init` installs them and wrapper `make update` re-syncs them from the
> locked pin (structure refreshed, operator `env.hcl` preserved, state never
> touched). Terragrunt sources the modules from
> `git::https://github.com/loic-roux-404/plateforme.git//<module>?ref=<locked rev>`;
> `PLATFORM_DIR` overrides everything to a plateforme working tree. See
> `docs/4-distribution.md`. The in-repo `terragrunt/` tree is removed — the wrapper owns all units and state.

```bash
# From the wrapper (cd secrets; or make -C secrets tg LAYER=... ARGS=...):
nix run github:loic-roux-404/plateforme#paas -- tg cloud/local apply      # Layer 1: local libvirt VM
nix run github:loic-roux-404/plateforme#paas -- tg cloud/contabo apply    # Layer 1: Contabo VPS
nix run github:loic-roux-404/plateforme#paas -- tg network/contabo apply  # Layer 2: DNS, Nix deploy, k3s config fetch
nix run github:loic-roux-404/plateforme#paas -- tg paas/contabo apply     # Layer 3: cert-manager, dex, longhorn, mesh
nix run github:loic-roux-404/plateforme#paas -- tg apps/contabo apply     # Layer 4: windmill, litellm, etc.
nix run github:loic-roux-404/plateforme#paas -- t3 apply contabo           # T3 topology (desktop <-> node): desktop-only, never CI

# Get outputs (e.g., kubeconfig)
nix run github:loic-roux-404/plateforme#paas -- tg network/contabo output -json k3s_config | yq -p json -o yaml

# Login to the cluster (kubectl) — from the plateforme repo:
make login                 # local env (default)
make login ENV=contabo     # production (delegates to make -C secrets login ENV=contabo)
```

> **kubectl access**: `make login` delegates to the wrapper's `paas login [env]`, which evals the Terraform-generated kubectl setup command from `tf-root-paas`. Dex is the only kube login method: `oidc_login_setup_command_ops` wires the `oidc` user (kubectl oidc-login exec plugin against `https://dex.<paas_base_domain>`) and the `plateforme` cluster at `k3s_endpoint` (the `kube.mesh.<paas_base_domain>` hostname when set) + CA, then activates the `plateforme` context. With the mesh on, the command first joins the machine to NetBird: it runs `sudo netbird up` (browser login) when the machine is not a connected peer. Run it before any `kubectl` command; it requires the paas layer to be applied (state present). There is no certificate or ServiceAccount fallback; `enable_dex` must stay true.

### Secrets Management

```bash
# Edit secrets (SOPS + age, uses ssh-to-age from default flake shell).
# ./secrets IS the wrapper repo (private clone) — author secrets there;
# rotation = 1 commit in the wrapper, no k3s-paas lockfile bump
# (k3s-paas takes no secrets input).
sops secrets/prod.yaml
sops secrets/local.yaml
sops secrets/darwin.yaml
```

## Key Conventions

### Nix / NixOS

- **Flake-based**: All NixOS and darwin configs are defined in `flake.nix`
- **Custom options**: The `paas.*` namespace is defined in `nixos-options/default.nix`
- **srvos**: Uses `numtide/srvos` for server-optimized NixOS defaults
- **nixos-generators**: Used for building qcow2 images
- **nix-darwin**: macOS configuration with libvirt, dnsmasq, and home-manager
- **linux-builder**: x86_64-linux cross-compilation via `nix.linux-builder` on Apple Silicon. It serves double duty as a Docker host (`DOCKER_HOST=tcp://127.0.0.1:2375`); see [Linux builder VM networking](#linux-builder-vm-networking) below.

### nix-darwin (macOS control host)

The macOS host runs several `launchd` daemons (configured in `nixos-darwin/configuration.nix`) that the local development flow depends on:

- **libvirtd + virtlogd**: Keep the local hypervisor running so the Terraform libvirt provider (`tf-modules-cloud/libvirt`) can provision the local NixOS VM during `terragrunt/cloud/local`.
- **dnsmasq**: Resolves `*.${dns.name}` to the kube IP (`kube.addr`), giving stable hostnames for local ingress hosts.
- **minio**: Local S3-compatible server on `127.0.0.1:9000` (console `:9001`, creds `minioadmin`/`minioadmin`). Used as the Longhorn backup target in the local environment: `tf-root-paas` passes it as `object_storage` → `tf-modules-k8s/longhorn` creates the `longhorn-s3-credentials` secret and sets `backupTarget = s3://...`.
- **pebble**: Local ACME server used as the cert-manager issuer in the `local` Let's Encrypt environment. Its root CA is imported into the macOS system keychain on activation.
- **litellm**: Local LLM gateway on `127.0.0.1:4000` exposing OpenCode Zen and the Z.ai GLM coding plan behind both OpenAI (`/v1/chat/completions`) and Anthropic-compatible (`/v1/messages`) endpoints. It is the **only** proxy for provider endpoints — no other adapter or translator sits in front of a provider. Unlike the daemons above it is a **user LaunchAgent managed by home-manager** (`launchd.agents.litellm` in `nixos-darwin/litellm.nix`, label `org.nix-community.home.litellm`), because it needs to read the user-scoped SOPS secrets; logs go to `~/Library/Logs/Litellm/`. No auth on the proxy (localhost trust); restart with `launchctl kickstart -k gui/$(id -u)/org.nix-community.home.litellm`. Claude Code uses it instead of direct provider APIs. Only chat-completions-capable model ids can be served: litellm forwards that protocol upstream, so Responses-only ids (`muse-*`, `grok-4.x`, `gpt-*-luna`, `claude-haiku-5-5`, …) are not available at all.
- **rtk-proxy**: rtk LLM proxy (BUSL-1.1, separate release archive from the Apache-2.0 `rtk` CLI; packaged in `nixpkgs/rtk-proxy.nix`, wired by `nixos-darwin/rtk-proxy.nix`) as a **user LaunchAgent** (`org.nix-community.home.rtk-proxy`) on `127.0.0.1:8080`. Claude Code points at it (`claude-code.nix` `ANTHROPIC_BASE_URL`); it normalises tool output / cache-aligns and forwards to litellm (`RTK_PROXY_ANTHROPIC_UPSTREAM = http://127.0.0.1:4000`), so litellm stays the only provider-facing proxy. Logs `~/Library/Logs/RtkProxy/`; restart `launchctl kickstart -k gui/$(id -u)/org.nix-community.home.rtk-proxy`; usage stats `rtk llm-proxy stats`. Do not run `rtk llm-proxy service`/`start` self-management — the agent owns the daemon (KeepAlive wins anyway).
- **netbird**: the NetBird client is a nix-darwin launchd daemon (`services.netbird.enable`, `org.nixos.netbird`), with the peer CLI also installed by home-manager. `make login` starts it with `sudo netbird up` when the machine is not a connected peer. `make bootstrap` does not log into NetBird. Pair after deployment with `paas t3 apply contabo` (the desktop-applied topology unit), or use the ops-only `/pairing/` pages for phones/browsers (`t3.mesh` for the node, `mac.mesh` for the Mac — each mints its own client codes). An expired SSO session still requires the browser login.

#### Linux builder VM networking

The `linux-builder` VM (root LaunchDaemon `org.nixos.linux-builder`, also the Docker host) has two NICs: `eth0` SLiRP NAT (`10.0.2.15`, only `virtualisation.forwardPorts` reachable: `31022` SSH, `2375` Docker API) and `eth1` `vmnet-shared` (`192.168.2.x` on host `bridge100`, **every port** natively reachable). Rules:

- Reach guest services at the vmnet address from `linux-builder-ip` — never add SLiRP forwards (`hostfwd` has no wildcard; a bound port refuses the whole VM start).
- Containers must publish on the wildcard (`"8787:8787"`, not `"127.0.0.1:8787:8787"`) or they stay unreachable over vmnet.
- NIC layout changes need the VM disk recreated (`nix.linux-builder.ephemeral = false` reuses `/var/lib/linux-builder/nixos.qcow2`).
- Docker CLI plugins come from Nix (`DOCKER_CLI_PLUGIN_DIRS`); a dangling `~/.docker/cli-plugins` entry silently shadows them — delete it.
- `make bootstrap` restarts the builder only when its LaunchDaemon plist changes (any `nix.linux-builder.config` change); watch for `reloading service org.nixos.linux-builder`.

Full recipes (diagnosis commands, reload table, plugin-shadowing incident): trail learning "Linux builder VM networking, docker plugin shadowing, and when bootstrap reloads the VM".

**Relation to `cert-manager` and `internal-ca` modules** (`tf-root-paas`, local env only):

- `tf-root-paas` derives the cluster gateway IP from the ingress controller IP and points cert-manager at pebble: ACME URL `https://<gateway-ip>:14000/dir`.
- The pebble root CA is fetched from `https://<gateway-ip>:15000/roots/0` via `data.http`, injected as `internal_acme_ca_content`, and the `cert-manager` module publishes it as the `acme-internal-root-ca` ConfigMap (with `reflector.v1.k8s.emberstack.com` annotations) so pods trust pebble-issued certs.
- The `internal-ca` module (only applied when `cert_manager_letsencrypt_env == "local"`) patches CoreDNS to resolve the internal ingress hosts to the ingress controller IP.
- On Contabo, these daemons are not used: cert-manager targets Let's Encrypt staging/prod and `internal-ca` is skipped.

### Terraform / Terragrunt

- **4-layer architecture**: cloud → network → paas → apps
- **State backends**: prod (contabo) units use the Contabo S3 bucket `plateforme-tfstate` (key `<env>/<path>/terraform.tfstate`), bootstrapped by the local-backend `cloud/state` unit; local-env units stay on the local backend (wrapper `terragrunt/.terragrunt/<env>/<path>/terraform.tfstate`). CI applies all prod layers from the **wrapper repo** (`org-404/secrets` `.github/workflows/terraform-apply.yml`, golden source `skeleton/.github/workflows/`; `terragrunt run --all --filter '*/contabo' --filter '!./t3/**'` — the desktop-only `t3/contabo` unit is pinned out; apply it from the desktop with `paas t3 apply contabo`) against the wrapper locked pin — runbook + required repo secrets in `docs/12-state-cd.md`
- **SOPS integration**: `sops_decrypt_file()` in `env.hcl` injects secrets as Terraform variables
- **Module composition**: `tf-root-*` modules compose `tf-modules-*` into deployable stacks
- **Helm releases**: Kubernetes apps deployed via `helm_release` with `atomic = true` and `take_ownership = true`
- **Kubernetes provider**: Uses `kubernetes_*` resources (not `kubectl` provisioner)
- **kubectl access**: Never look for or copy kubeconfig files manually. Cluster access is always via `make login` (or `make login ENV=contabo`) before any `kubectl` command — Dex OIDC, the only kube login method. There is no certificate or ServiceAccount fallback.

### Generated credentials & outputs

Service modules (supabase, windmill, etc.) often need a generated admin/login credential that the operator must use to sign in. Follow these conventions so the operator never has to ask for them:

- **Generate, don't hardcode**: Create admin/login credentials with `random_password` resources in the module, never inline literals. Wire them into the helm `values` / `kubernetes_secret` and re-expose them as `output ... { sensitive = true }` on the module, then thread matching sensitive outputs up through the `tf-root-*` composition module.
- **Always surface after apply**: After any apply that creates or rotates such outputs, proactively print the exact retrieval command(s) for the operator — do not wait to be asked. Use the standard output one-liner:

```bash
# Retrieve a sensitive/generated output (e.g. a generated admin password)
make -C secrets tg LAYER=apps/contabo ARGS='output -json <output_key>'
make -C secrets tg LAYER=apps/contabo ARGS='output -json <output_key_2>'
```

- **Include the login entry point**: Alongside the creds, print the URL the operator should open (e.g. `https://<app>.<paas_base_domain>/`) and any gotcha that affects login (e.g. "browser may have a cached Dex redirect — use incognito", "Kong basic-auth: pod restart required after secret rotation").

### Post-apply checklist for service modules

When a service-module apply finishes, verify and report in this order before declaring done:

1. Pods ready: `kubectl --context plateforme get pods -n <namespace>` — all `1/1 Running` (or expected count).
2. Helm release healthy: `helm --kube-context plateforme list -n <namespace> -a` — status `deployed` (not `pending-install` / `failed`).
3. Ingress reachable: `curl -sI -o /dev/null -w 'HTTP %{http_code}\n' https://<app>.<paas_base_domain>/` — expect a sane code (200/302/401 per the auth design), not a connection error.
4. Surface login credentials + URL (see **Generated credentials & outputs** above).

### Local apps-layer testing (partial stack, one app at a time)

The local libvirt VM has ~6 GiB RAM and a 24 GiB disk. Rules for testing apps charts locally:

- **One app per run.** Use the wrapper unit `apps/local` (`paas tg apps/local`); its `env.hcl` has `enable_n8n` / `enable_supabase` / `enable_windmill` flags — flip exactly one on, apply via `paas tg apps/local apply`, verify with the post-apply checklist, then `destroy` before testing the next app. Never enable several apps at once.
- **Check headroom first**: `ssh admin@<node_ip> free -m` and `df -h /`. Under ~2 GiB free RAM or ~3 GiB free disk, prune before applying: delete stale pods (`kubectl delete pods -A --field-selector=status.phase!=Running`), then `crictl rmi --prune` on the node (`--runtime-endpoint unix:///run/k3s/containerd/containerd.sock`), then `sudo fstrim -a` — fstrim both frees the VM and shrinks the host qcow2.
- **Stale state poisons retries**: after a failed atomic helm install, PVCs and old PGDATA survive. Delete the app namespace (`kubectl delete ns <ns>` — force-delete pods first if PVCs stick Terminating) before re-applying; a fresh DB PVC is mandatory when the chart generates random passwords.
- **Never grow the VM disk.** `disk_size_gib` is capped at 24 GiB by a variable validation — the qcow2 lives on the macOS host disk, so growth fills the laptop. Disk pressure is fixed by pruning, not resizing.
- **Retry budget**: after 2 identical helm failures, stop retrying — read pod logs/events (duplicate env keys, invalid secret keys, stale PVC, Node heap OOM, probe timeouts) and fix the module. Chart majors move schemas (supabase 0.5→0.8: env maps→`{name,value}` lists).

### Secrets

- **Wrapper inversion (2026-01)**: the private `./secrets` repo (org-404/secrets) is the *main flake* — it pins plateforme (this repo) as a flake input and hosts the wrapper `flake.nix`/`Makefile`. plateforme is the public product and takes **no secrets input**. `make bootstrap` in plateforme delegates to `./secrets`, which (a) injects the real `darwin.yaml` via `secretsSopsFile` on `mkDarwinSystem`, and (b) accepts `PLATFORM_DIR=<path>` to add `--override-input plateforme path:<path>` so that checkout's *working tree* is validated instead of the lock pin (default: no override, pure pin).
- **SOPS + age**: Secrets encrypted with age keys derived from SSH keys
- **Two recipients**: Operator key + VM host key (for NixOS deployment)
- **Per-environment files**: `local.yaml`, `prod.yaml`, `darwin.yaml` — authored in the wrapper repo (`./secrets`, a nested clone) only
- **Standalone darwin eval**: `sops-defaults/darwin.yaml` (tracked placeholders) keeps `nix eval/build .#darwinConfigurations.*` working without `../secrets` — values are fake by design
- **Runtime secrets**: NixOS deploy module creates transient secrets on the VM via SOPS
- **OpenBao is the in-cluster credential authority** (paas layer `tf-modules-k8s/openbao` server + `openbao-credentials`, apps layer `openbao-config`): SOPS stays the bootstrap source; service credentials are seeded or generated by OpenBao entropy into KV entries written once (`ignore_changes`), so a rotation in the UI survives every later apply and consumers read the live value on their next apply. UI `openbao.mesh.<paas_base_domain>`, NetBird `ops`/`ci` + Dex GitHub login (ops policy is read-only). See `docs/8-apps.md` and `docs/5-mesh-access.md`.
- **Pin hygiene**: wrapper `flake.lock` = last-known-good; bump with `make -C ../secrets update` only after a green `make bootstrap`

### Kubernetes Platform

- **RKE2**: Single-node cluster with Canal CNI
- **Ingress**: NGINX ingress controller
- **TLS**: cert-manager with Let's Encrypt (staging/prod) or internal CA (local)
- **Auth**: Dex OIDC for kube login (GitHub org/team based) and Windmill SSO (Dex static client id `windmill`, apps layer `oauths` entry keyed `dex`; Dex admits org members of the ops/apps teams, windmill creates each SSO user at first login; on Community Edition the `admins` workspace is superadmin-only, so SSO users land in the team workspace `apps` (auto-add, developer role) — group-to-role mapping is Enterprise Edition). Admin UIs have one gate: NetBird identity — NetBird Reverse Proxy (BYOP pod `tf-modules-k8s/netbird-proxy`, paas layer) with NetBird-Only Access (groups `ops`/`ci`; windmill, supabase and litellm use the built-in `All` group — any connected mesh peer, app login or the LiteLLM master key is the account gate), direct-upstream targets on the admin ClusterIP Services. No admin ingress, no operator routing peer; the five services are `restful_resource` objects (the netbird provider lacks `private`/`access_groups`). Cluster inspection runs from VS Code over the kubectl path (Kubernetes extension + read-only `kubernetes` MCP server, `.vscode/`), not a web UI. The node's T3 Code worker (`nixos/t3code.nix`, bound to the node's `flannel.1` address) is fronted the same way as `t3.mesh.<paas_base_domain>`, `ops`-only, when `enable_t3_worker` is set; `/pairing/` on that host (and on `mac.mesh`) is a small one-time-token mint page; `paas t3 apply contabo` links desktop and node declaratively. `node.mesh.<paas_base_domain>` is the node's generic mesh name. See `docs/5-mesh-access.md`. Public routes rely on the app's own auth (n8n webhook auth, Supabase API keys and JWT).
- **Storage**: Longhorn with S3 backup target
- **Observability**: VictoriaMetrics (metrics) + VictoriaLogs (logs) in `tf-modules-monitoring/victoria` (paas layer): vmagent scrapes, vlagent collects pod logs and the RKE2 kubelet/containerd files, the host journal goes through `systemd-journal-upload`, vmalert -> Alertmanager (Discord only with `monitoring_discord_webhook_url`). Single UI `metrics.mesh.<domain>` (Perses: metrics dashboards + LogsQL logs dashboard, namespace/pod variable selects), NetBird `ops` only; the databases' built-in UIs are in-cluster only. Apps are scraped by Service label `monitoring: "true"` + a port named `metrics`. See `docs/11-monitoring.md`.
- **DNS**: CoreDNS wildcard for internal hosts (local), Gandi for production

## Common Pitfalls

Debug recipes live in **trail learnings** (`.trail/learnings/`): run `trail ask "<symptom>"` before debugging — the hook surfaces the ones matching the task. Without trail, grep that directory directly. Only always-on guardrails stay here; original numbering is kept, moved numbers are indexed at the end of this section.

4. **Libvirt on macOS**: Requires `libvirtd` and `virtlogd` launchd daemons (configured in `nixos-darwin/configuration.nix`).

5. **SOPS decryption failures**: Ensure `SOPS_AGE_KEY` and `SOPS_AGE_RECIPIENTS` are set (exported automatically in `nix develop` shellHook from `~/.ssh/id_ed25519` via `ssh-to-age`; `paas tg` also derives them itself).

6. **Never `darwin-rebuild switch` from k3s-paas standalone**: without the wrapper, `mkDarwinSystem` falls back to `sops-defaults/darwin.yaml` — *placeholder* values that would activate fake API keys onto the real machine. Always bootstrap via `make bootstrap` (delegates to `../secrets`, which injects the real `darwin.yaml` via `secretsSopsFile` and builds the sibling working tree via `--override-input`). Likewise never author secrets under `./secrets` — it is a symlink to `../secrets`, the single authoring copy.

7. **`darwin-rebuild switch` fails with "path … does not exist" for a new `.nix` file**: the flake only sees git-tracked files. `git add` the new module before switching.

8. **Local paas apply must never manage the GitHub org**: `tf-root-paas` has `enable_github_integration` (default `true` for contabo). `paas/local/env.hcl` sets it `false` — the wrapper points at the same real org as prod, and `repo_secrets`/`repo_variables` have no env prefix, so a local apply would overwrite prod repo secrets with local values (kube.test CA, local dex client, minioadmin S3). If a local wrapper's state still tracks `github_actions_*` resources from a pre-gate run, the next gate-off apply DESTROYS them on GitHub. Forget them first: strip the resources from `secrets/terragrunt/.terragrunt/local/paas/local/terraform.tfstate` (or `terragrunt state rm` each) before switching the gate off. Restore prod values with the contabo state: `(cd secrets && nix run github:loic-roux-404/plateforme#paas -- tg paas/contabo apply -auto-approve -replace=<each github_actions_secret address>)` (secrets are write-only; a plain apply sees no drift).

9. **Fresh local cluster: phase the apiserver OIDC authn** — enabling `paas.kube.apiserverOidcAuthn` before dex exists rejects ALL pod service-account tokens (node NotReady). `paas reset` phases it: `deploy-bootstrap` attr → paas apply → `deploy`. Phasing + pebble CA refresh recipe in the "Local cluster debugging" learning.

10. **Keep `cluster-domain` explicit in the rendered rke2 config** — omitting it makes the apiserver fall back to `cluster.local` and every pod token fails (`invalid bearer token`, CNI sandboxes stuck). Details in the "NixOS deploy traps" learning.

11. **NixOS deploy may auto-reboot (switchInhibitors)** — e.g. dbus→broker refuses a live switch; `tf-modules-nix/deploy` retries via boot + reboot. Expect ~5 min single-node downtime. Details in the "NixOS deploy traps" learning.

12. **Firewall backend is iptables-nft**: `networking.firewall.extraInputRules` is a silent no-op — use `extraCommands` in iptables syntax ending `-j nixos-fw-accept`. Details in the "NixOS deploy traps" learning.

13. **`sops-install-secrets.service` does not exist here** — never `After=`/`Requires=` that unit (fails the transaction); order activation scripts with `lib.stringAfter [ "setupSecrets" ]`. Details in the "NixOS deploy traps" learning.

14. **A secret-value-only deploy never reaches the node without the `changed_secrets` trigger**: SOPS secrets live at a runtime path (`sops.defaultSopsFile`, `validateSopsFiles = false`), so a value-only rotation does not change the toplevel derivation and `tf-modules-nix/deploy` would skip `nixos-rebuild switch`. `terraform_data.deploy.triggers_replace` includes `data.local_sensitive_file.encrypted_secrets.content` for this reason — removing it silently drops rotated secrets (e.g. `sshAllowlist`).

15. **Dex is the only kube login method**: `enable_dex` must stay true. Do not disable Dex or `paas.kube.apiserverOidcAuthn` while enabling the mesh: the admin UIs move to NetBird, but people and CI keep authenticating through Dex. GitHub-hosted runners join NetBird with the ephemeral `NETBIRD_SETUP_KEY`, then use `setup-kube-dex` (Dex token exchange).

18. *(Removed 2026-12-13: the admin-host source-IP allowlist was deleted — NetBird identity is the gate.)*

19. **The prod firewall lists live in two files**: `nixos/contabo.nix` (global lists + the CIDR `extraCommands`) and `nixos/contabo-master-0.nix` (`interfaces.ens18.allowedTCPPorts`). `lib.mkForce` replaces a list, and `interfaces.<name>.*` only adds, so both files must be edited together whenever 6443 enters or leaves the public surface. Leave `nixos/configuration.nix` alone: the local VM reaches its own apiserver through that list.

20. **Apply the paas layer before the apps layer after a pin bump**: `tf-root-apps` takes `enable_mesh` from the paas layer output and validates it true. An apps apply against a paas state that predates the reverse-proxy path must fail instead of deploying admin UIs with no gate. (History: this gate was `admin_ingress_class`, before that `admin_ingress_annotations`, before that `oauth2_proxy_ingress_annotations` — all removed.)

21. **The admin UIs have a single gate**: NetBird identity via the reverse proxy. `enable_mesh` must stay `true` and requires both `netbird_api_token` and `netbird_proxy_token` (validations reject otherwise). The operator, internal ingress, `admin_ingress_class` plumbing, `paas-admin` group/policy and supabase `mesh_host` were removed 2026-12-13; n8n `mesh_host` stays required (it pins `editorBaseUrl`). The CI setup key (`netbird_setup_key.ci`) needs an existing NetBird group `ci`: Terraform reads it, it does not create it. While the group is missing, the paas plan stops with `Error: No match` on `data.netbird_group.ci`; create the group by hand.

### Moved to trail learnings (original numbers preserved)

| Old # | Learning title |
|-------|----------------|
| 1, 2, 3, 11, 26, 28 | Local cluster debugging: phased OIDC authn, DNS caches, CoreDNS deadlock, pebble ACME while the Mac is a mesh peer |
| 7, 9 (+ builder deep-dives) | Linux builder VM networking, docker plugin shadowing, and when bootstrap reloads the VM |
| 12, 13, 15, 16 | NixOS deploy traps: reboot inhibitors, cluster-domain, firewall backend, sops activation ordering |
| 14 | Docs diagrams must stay Mermaid 9.3 compatible |
| 20, 29, 31 | Windmill and Supabase chart traps: DB roles, editor websockets, and ingress rewrites |
| 24, 30 | NetBird reverse proxy lifecycle: token-first apply, vanishing peers, and the node setup key |
| 25, 27 | Stuck-Terminating pods poison cluster operations on the single node |

New failure modes go to trail learnings too (`trail note`), not back into this list — unless they are always-on guardrails against irreversible damage.

## Environment Variables

| Variable | Purpose | Default |
|----------|---------|---------|
| `ENV_NAME` | Terragrunt environment name | `prod` |
| `ARCH` | Architecture for local libvirt | `aarch64` |
| `VARIANT` | Darwin builder variant | `builder` |
| `TARGET` | NixOS build target | `initial` |
| `SOPS_AGE_KEY` | Age private key for SOPS | Derived from `~/.ssh/id_ed25519` |
| `SOPS_AGE_RECIPIENTS` | Age public keys for SOPS | Derived from `~/.ssh/id_ed25519.pub` |

## Documentation

- [README.md](README.md) - Setup and usage instructions
- [docs/1-install.md](docs/1-install.md) - Installation guide
- [docs/2-help.md](docs/2-help.md) - FAQ and troubleshooting
- [docs/3-skeleton.md](docs/3-skeleton.md) - New-user bootstrap via the example wrapper template
- [docs/4-distribution.md](docs/4-distribution.md) - Wrapper-repo distribution contract
- [docs/5-mesh-access.md](docs/5-mesh-access.md) - NetBird admin access (chosen direction: reverse proxy, no admin ingress)
- [docs/6-nix-options.md](docs/6-nix-options.md) - `paas.*` NixOS options reference (node enrolment, SSH gate, cluster shape)
- [docs/7-ci-access.md](docs/7-ci-access.md) - CI cluster access (ephemeral setup key, setup-kube-dex, cms-hugo test pattern)
- [docs/index.md](docs/index.md) - Architecture overview

## Related Skills

This repository has custom skills in `.agents/skills/`:
- `caveman*` - Token-efficient communication modes
- `cntb` - Contabo info retrieval via the `cntb` CLI (single source of truth for Contabo subscription info; no Contabo API/web console)
- `libvirt` - libvirt VM provisioning expertise
- `nix-platform` - Nix/NixOS/nix-darwin practices
- `paas-debug-loop` - wrapper `paas` deploy loop: doctor gates, per-layer verification, bounded-retry failure protocol, browser fallback
- `sops-secrets-platform` - SOPS + age secrets management
- `terraform-engineer` - Terraform conventions
- `terragrunt-platform` - Terragrunt orchestration

## Custom Agents

Custom agent sources live in `.agents/local-skills/agents/` (`.agent.md`, committed like the rest of `local-skills`). Each agent has a focused role and a minimal tool set. All agents load the `caveman` skill for token-efficient output; reviewers also load `caveman-review`.

`make agents-update` copies them verbatim into two **gitignored mirrors**: `.github/agents/` (VS Code) and `.claude/agents/` (Claude Code). The `agents/` subdir is ignored by `npx skills add`, so `make skills-update` is unaffected. The same source file serves both runtimes, so the frontmatter is bilingual:

- `name` — kebab-case (Claude requirement, harmless in VS Code)
- `tools` — union of both vocabularies: VS Code names (`read`, `execute`, `search`, `web`, `agent`, extension ids, `mcp-server/*`) + Claude names (`Read`, `Bash`, `Grep`, `Glob`, `Agent`, `WebSearch`, `WebFetch`, `mcp__chrome-devtools`); each runtime ignores names it doesn't know
- `model` — **omitted**: one scalar cannot be valid for both runtimes. Claude subagents take `CLAUDE_CODE_SUBAGENT_MODEL` (glm flash); VS Code falls back to its default model
- `permissionMode` / `argument-hint` / `skills` — VS Code-only keys, ignored by Claude

```bash
make agents-update   # cp .agents/local-skills/agents/*.agent.md -> .github/agents/ + .claude/agents/
```

| Agent | Role | When to use |
|-------|------|-------------|
| `orchestrator` | Default entry point: routes tasks to the right specialist; falls back to general work itself in caveman full mode | Start any task without a specialist pre-selected |
| `cloud-enabler` | Bootstrap and provision cloud/libvirt VMs, images, and initial connectivity | Layer-1 (cloud) Terragrunt changes, VM provisioning, image builds |
| `cloud-architect` | Plan cross-layer infrastructure and application architecture, and prepare validated deployment, rollback, and release plans | New features, environment changes, ADRs, design docs, and exact preflight/execution steps for operators |
| `platform-implementer` | Implement configurations across SOPS, Terragrunt, Terraform, and providers | Approved implementation tasks that touch multiple layers |
| `service-deployer` | Deploy and operate helm-based Kubernetes services serving direct business cases (n8n, supabase, windmill, postgres, valkey, mongodb, minio) | Add/tune/debug service modules under `tf-modules-services/` and `tf-root-apps`, layer-4 (apps) Terragrunt changes |
| `architecture-reviewer` | Review platform boundaries, dependencies, resilience, security, and tradeoffs | Design decisions and architecture-level change review |
| `iac-reviewer` | Review Terraform, Terragrunt, Nix, Helm, Kubernetes, and SOPS secret-wiring plans or diffs | After infrastructure changes or before apply |
| `nix-maintainer` | Maintain and debug Nix, nix-darwin, and NixOS configs | Nix evals, builds, store analysis, option lookups |
| `ai-architect` | Design AI agentic systems: agents, skills, prompts, MCP servers, team workflows | Search/install/customize agentic assets, add MCP servers, design agent teams, self-test workflows |

## MCP Servers

Configured in `.vscode/mcp.json` and available to agents that list them in `tools`:

| Server | Purpose |
|--------|---------|
| `kubernetes` | Read-only cluster state (pods, services, ingress) via `kubectl`-style MCP |
| `chrome-devtools` | Browser automation for UI validation and ingress checks |
| `terraform` | Terraform/Terragrunt plan, validate, and inspect via MCP |
| `agent-lsp` | LSP orchestration for Nix, Terraform, YAML, Bash, JSON, Dockerfile, Helm, Markdown |
| `github` | GitHub API for repo/team/secret debugging (uses `GITHUB_TOKEN` env var) |

**Note**: `agent-lsp` expects the `agent-lsp` binary on your `PATH` (install via the project's install script or package manager). The LSP servers themselves (`nil`, `terraform-ls`, `yaml-language-server`, etc.) are provided by the `devShells.default` and home-manager packages.
