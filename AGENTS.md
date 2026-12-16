# AGENTS.md

This file provides guidance to AI coding agents working in this repository.

## Project Overview

This is a **Kubernetes PaaS (Platform as a Service)** infrastructure project that deploys a single-node RKE2 cluster on either:
- **Contabo VPS** (production)
- **Local libvirt VM** (development/testing)

The stack uses:
- **NixOS** for immutable infrastructure and VM image building
- **Terraform/Terragrunt** for infrastructure provisioning and Kubernetes app deployment
- **SOPS + age** for secrets management
- **RKE2** as the Kubernetes distribution
- **Dex** for authentication (kube login only) and **NetBird** for network access (the only gate on the admin UIs)
- **cert-manager** for TLS certificates
- **Longhorn** for persistent storage

Beyond the cluster itself, the **macOS host (nix-darwin)** used to set up and operate the PaaS is also configured in this repo:
- **home-manager** environment config (shells, git, editors, tools)
- **AI development stack** (Claude Code, VS Code chat) — all routed through the local LiteLLM gateway at `http://127.0.0.1:4000` (`nixos-darwin/litellm.nix`), which fronts OpenCode Zen and the Z.ai GLM coding plan behind OpenAI- and Anthropic-compatible endpoints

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
│   ├── vscode-agent.nix      # VS Code chat language models (via local litellm proxy)
│   └── user-default.nix      # Default user settings (homebrew, shell)
├── nixos-options/            # Custom NixOS option definitions (paas.*)
├── tests/                    # Shell tests for the node scripts
│   └── ssh-gate.sh           #   SSH gate ruleset: docker integration on the linux-builder
├── nix-lib/                  # Nix library functions
│   └── mkDarwinSystem.nix    # Darwin system builder (takes secretsSopsFile param)
├── sops-defaults/            # Example encrypted sops file (placeholders) so
│   └── darwin.yaml           #   standalone k3s-paas darwin eval/build works
├── secrets/                  # GITIGNORED real dir (nested clone of org-404/secrets):
│                              #   the private wrapper repo — authoring copy for
│                              #   secrets + wrapper flake (bootstrap)
├── nixpkgs/paas-cli.nix      # paas CLI + skeleton wrapper template (packaged)
├── terragrunt/               # VESTIGIAL stubs (dependencies.hcl only) — all
│                              #   units live in skeleton/ (golden source) and
│                              #   the wrapper (deployment copy + state)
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
│   ├── netbird-proxy/        # BYOP NetBird reverse proxy pod (NetBird-Only admin access)
│   ├── metrics-server/       # Metrics server
│   └── pinniped/             # (empty, placeholder)
├── tf-modules-nix/           # Terraform modules for Nix deployment
│   └── deploy/               # NixOS deployment via SOPS + SSH
├── tf-modules-services/      # Terraform modules for applications
│   ├── litellm/              # Shared LLM gateway (nix-built image, CI-pushed to GHCR latest)
│   ├── listmonk/             # Newsletter/mailing list
│   ├── minio/                # (empty, placeholder)
│   ├── mongodb/              # MongoDB database
│   ├── n8n/                  # n8n workflow automation
│   ├── postgres/             # PostgreSQL database
│   ├── smtp-relay/           # SMTP relay (postfix)
│   ├── supabase/             # Supabase backend-as-a-service
│   ├── valkey/               # Valkey (Redis fork) cache
│   └── windmill/             # Windmill code-first workflows and apps
├── tf-modules-github/        # Terraform modules for GitHub
│   ├── repos-config/         # Repository secrets/variables
│   └── team/                 # Team management
├── tf-modules-monitoring/    # Monitoring stack (WIP)
│   ├── grafana/              # (empty)
│   ├── loki/                 # (empty)
│   └── victoria/             # (empty)
├── tf-root-*/                # Terraform root modules (composition layer)
│   ├── tf-root-network/      # Network layer composition
│   ├── tf-root-paas/         # PaaS layer composition
│   └── tf-root-apps/         # Apps layer composition
├── skeleton/                  # GOLDEN SOURCE of the private wrapper repo:
│                              #   `paas` script + terragrunt/ unit templates
│                              #   (cloud/network/paas/apps × local/contabo).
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
make bootstrap-contabo  # x86_64-darwin (for Contabo builds)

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

# Paas root gates (mock providers, no cluster or GitHub org): enable_mesh must
# be true, the operator class is mandatory (no allowlist fallback), and the CI setup
# key needs only the NetBird token. Same scratch-copy rule, plus the sibling
# modules the root sources.
mkdir -p /tmp/paas-tf-root/tf-modules-cloud && cp -R tf-root-paas tf-modules-k8s tf-modules-github /tmp/paas-tf-root/ && cp -R tf-modules-cloud/contabo-s3 /tmp/paas-tf-root/tf-modules-cloud/
terraform -chdir=/tmp/paas-tf-root/tf-root-paas init -backend=false && terraform -chdir=/tmp/paas-tf-root/tf-root-paas test
```

### Terragrunt (4-layer apply sequence)

> **Wrapper-only (2026-12)**: ALL deployment runs from the **private wrapper
> repo** (`./secrets`) via its `paas` script, pinned by the wrapper `flake.lock`.
> Unit templates live in `skeleton/terragrunt/` (golden source, local + contabo);
> `paas init` installs them and wrapper `make update` re-syncs them from the
> locked pin (structure refreshed, operator `env.hcl` preserved, state never
> touched). Terragrunt sources the modules from
> `git::https://github.com/loic-roux-404/plateforme.git//<module>?ref=<locked rev>`;
> `PLATFORM_DIR` overrides everything to a plateforme working tree. See
> `docs/4-distribution.md`. The in-repo `terragrunt/` tree is vestigial stubs.

```bash
# From the wrapper (cd secrets, or make -C secrets tg LAYER=... ARGS=...):
./paas tg cloud/local apply      # Layer 1: local libvirt VM
./paas tg cloud/contabo apply    # Layer 1: Contabo VPS
./paas tg network/contabo apply  # Layer 2: DNS, Nix deploy, k3s config fetch
./paas tg paas/contabo apply     # Layer 3: cert-manager, dex, longhorn, mesh
./paas tg apps/contabo apply     # Layer 4: windmill, litellm, etc.

# Get outputs (e.g., kubeconfig)
./paas tg network/contabo output -json k3s_config | yq -p json -o yaml

# Login to the cluster (kubectl) — from the plateforme repo:
make login                 # local env (default)
make login ENV=contabo     # production (delegates to ./secrets/paas login contabo)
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
- **litellm**: Local LLM gateway on `127.0.0.1:4000` exposing OpenCode Zen and the Z.ai GLM coding plan behind both OpenAI (`/v1/chat/completions`) and Anthropic-compatible (`/v1/messages`) endpoints. It is the **only** proxy for provider endpoints — no other adapter or translator sits in front of a provider. Unlike the daemons above it is a **user LaunchAgent managed by home-manager** (`launchd.agents.litellm` in `nixos-darwin/litellm.nix`, label `org.nix-community.home.litellm`), because it needs to read the user-scoped SOPS secrets; logs go to `~/Library/Logs/Litellm/`. No auth on the proxy (localhost trust); restart with `launchctl kickstart -k gui/$(id -u)/org.nix-community.home.litellm`. Claude Code and VS Code chat both use it instead of direct provider APIs. Only chat-completions-capable model ids can be served: litellm forwards that protocol upstream, so Responses-only ids (`muse-*`, `grok-4.x`, `gpt-*-luna`, `claude-haiku-5-5`, …) are not available at all.
- **rtk-proxy**: rtk LLM proxy (BUSL-1.1, separate release archive from the Apache-2.0 `rtk` CLI; packaged in `nixpkgs/rtk-proxy.nix`, wired by `nixos-darwin/rtk-proxy.nix`) as a **user LaunchAgent** (`org.nix-community.home.rtk-proxy`) on `127.0.0.1:8080`. Claude Code points at it (`claude-code.nix` `ANTHROPIC_BASE_URL`); it normalises tool output / cache-aligns and forwards to litellm (`RTK_PROXY_ANTHROPIC_UPSTREAM = http://127.0.0.1:4000`), so litellm stays the only provider-facing proxy. Logs `~/Library/Logs/RtkProxy/`; restart `launchctl kickstart -k gui/$(id -u)/org.nix-community.home.rtk-proxy`; usage stats `rtk llm-proxy stats`. Do not run `rtk llm-proxy service`/`start` self-management — the agent owns the daemon (KeepAlive wins anyway).
- **netbird**: the NetBird peer CLI, a home-manager package (`nixos-darwin/home-manager.nix`) and not a daemon, so `make bootstrap` installs it. The login command starts it with `sudo netbird up` when the machine is not a connected peer; it is not registered as a service, so the next login starts it again after a reboot.

#### Linux builder VM networking

The Nix `linux-builder` VM runs as a root LaunchDaemon (`org.nixos.linux-builder`) and doubles as the Docker host for project dev stacks. It has **two** NICs:

| NIC | Backend | Address | Reachable from macOS |
|-----|---------|---------|----------------------|
| `eth0` | SLiRP (`-netdev user`) | `10.0.2.15` (NAT) | Only the ports in `virtualisation.forwardPorts`: `31022` (SSH, used by `nix.buildMachines`) and `2375` (Docker API → `DOCKER_HOST`) |
| `eth1` | `vmnet-shared` (`nixos-darwin/configuration.nix`) | `192.168.2.x` via DHCP on host `bridge100` | **Every port**, natively |

SLiRP cannot forward arbitrary ports — `hostfwd` has no wildcard or range form, and QEMU refuses to start the whole VM if any one listed host port is already bound. The `vmnet-shared` NIC solves that: any service the guest listens on is reachable at its `bridge100` address, with no NixOS rebuild and no port list to maintain.

- Find the guest address with `linux-builder-ip` (a `writeShellScriptBin` in `nixos-darwin/configuration.nix`; reads the DHCP lease for the fixed MAC `de:ad:be:ef:aa:bb`, falling back to `arp`).
- Containers must publish on the guest's **wildcard** address — `"8787:8787"` in compose, *not* `"127.0.0.1:8787:8787"`. A loopback-bound container stays unreachable over vmnet even though the port is open.
- Requires QEMU to run as root, which the LaunchDaemon already does.
- Changing the NIC layout requires recreating the VM disk: `nix.linux-builder.ephemeral` is `false`, so `/var/lib/linux-builder/nixos.qcow2` is reused and the guest config would otherwise not be rebuilt.

**Docker CLI plugins come from Nix, not `~/.docker/cli-plugins`.** The `docker-client` package in `nixos-darwin/home-manager.nix` wraps the CLI with `DOCKER_CLI_PLUGIN_DIRS` pointing at the `docker-plugins` symlink farm (`docker-buildx` + `docker-compose`). Docker's **user** plugin dir `~/.docker/cli-plugins` takes *precedence* over those, so a stale entry there silently shadows the working Nix plugin.

This bit us once: two dead symlinks from a long-gone Rancher Desktop install (`~/.docker/cli-plugins/docker-{buildx,compose}` → `/Users/loic/.rd/bin/…`, dated Mar 2023) made *every* project fail at:

```
fork/exec /Users/loic/.docker/cli-plugins/docker-buildx: no such file or directory
```

Confusingly, `docker compose version` and `docker system info` still worked — the `compose` plugin itself resolved from Nix, but `docker compose build` shells out to `buildx`, which hit the dead user-level link. Diagnose and fix with:

```bash
docker system info --format '{{range .ClientInfo.Plugins}}{{.Name}} -> {{.Path}}{{"\n"}}{{end}}'
for f in ~/.docker/cli-plugins/*; do [ -e "$(readlink "$f")" ] || echo "dangling: $f"; done
```

Delete any dangling entry under `~/.docker/cli-plugins` — the Nix plugin farm is already on the search path and needs no link there. Nothing in this repo recreates those links, so once removed they stay gone.

**When `make bootstrap` restarts the builder — and when it does not.** `make bootstrap` runs `darwin-rebuild switch`, and nix-darwin only reloads a LaunchDaemon when its **plist content changes** (it diffs `/run/current-system/Library/LaunchDaemons/org.nixos.linux-builder.plist` against `/Library/LaunchDaemons/…`). The plist embeds the *store path* of `linux-builder-start`, so:

| Change | Plist diff? | VM restarted? |
|--------|-------------|---------------|
| Anything inside `nix.linux-builder.config` (QEMU args, guest config, `forwardPorts`) | **yes** — new `linux-builder-start` path | yes |
| `ephemeral`, `maxJobs`, `workingDirectory`, … | yes | yes |
| Nothing / host-side files only | no | **no** — stays up, no downtime |

So a stale VM after editing builder config was *not* a reload bug; the common trap is editing the config, then checking the VM without running `make bootstrap` at all — or having an earlier `darwin-rebuild` already consume the change, so the next bootstrap correctly finds nothing to do. Confirm a reload happened by watching for `reloading service org.nixos.linux-builder` in the output, and compare PIDs across the run:

```bash
sudo launchctl list | grep linux-builder          # first column = daemon PID
sudo ps -Ao pid,command | grep '[q]emu-system'    # VM process
```

**Relation to `cert-manager` and `internal-ca` modules** (`tf-root-paas`, local env only):

- `tf-root-paas` derives the cluster gateway IP from the ingress controller IP and points cert-manager at pebble: ACME URL `https://<gateway-ip>:14000/dir`.
- The pebble root CA is fetched from `https://<gateway-ip>:15000/roots/0` via `data.http`, injected as `internal_acme_ca_content`, and the `cert-manager` module publishes it as the `acme-internal-root-ca` ConfigMap (with `reflector.v1.k8s.emberstack.com` annotations) so pods trust pebble-issued certs.
- The `internal-ca` module (only applied when `cert_manager_letsencrypt_env == "local"`) patches CoreDNS to resolve the internal ingress hosts to the ingress controller IP.
- On Contabo, these daemons are not used: cert-manager targets Let's Encrypt staging/prod and `internal-ca` is skipped.

### Terraform / Terragrunt

- **4-layer architecture**: cloud → network → paas → apps
- **Local state**: Terragrunt uses local backend (wrapper `terragrunt/.terragrunt/<env>/<path>/terraform.tfstate`)
- **SOPS integration**: `sops_decrypt_file()` in `env.hcl` injects secrets as Terraform variables
- **Module composition**: `tf-root-*` modules compose `tf-modules-*` into deployable stacks
- **Helm releases**: Kubernetes apps deployed via `helm_release` with `atomic = true` and `take_ownership = true`
- **Kubernetes provider**: Uses `kubernetes_*` resources (not `kubectl` provisioner)
- **kubectl access**: Never look for or copy kubeconfig files manually. Cluster access is always via `make login` (or `make login ENV=contabo`) before any `kubectl` command — Dex OIDC, the only kube login method. There is no certificate or ServiceAccount fallback.

### Generated credentials & outputs

Service modules (supabase, windmill, listmonk, etc.) often need a generated admin/login credential that the operator must use to sign in. Follow these conventions so the operator never has to ask for them:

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

- **One app per run.** Use the wrapper unit `apps/local` (`paas tg apps/local`); its `env.hcl` has `enable_n8n` / `enable_mail_relay` / `enable_supabase` / `enable_windmill` flags — flip exactly one on (supabase also needs `enable_mail_relay`), apply via `paas tg apps/local apply`, verify with the post-apply checklist, then `destroy` before testing the next app. Never enable several apps at once.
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
- **Pin hygiene**: wrapper `flake.lock` = last-known-good; bump with `make -C ../secrets update` only after a green `make bootstrap`

### Kubernetes Platform

- **RKE2**: Single-node cluster with Canal CNI
- **Ingress**: NGINX ingress controller
- **TLS**: cert-manager with Let's Encrypt (staging/prod) or internal CA (local)
- **Auth**: Dex OIDC for kube login only (GitHub org/team based). Admin UIs have one gate: NetBird identity — NetBird Reverse Proxy (BYOP pod `tf-modules-k8s/netbird-proxy`, paas layer) with NetBird-Only Access (groups `ops`/`ci`), direct-upstream targets on the admin ClusterIP Services. No admin ingress, no operator routing peer; the four services are `restful_resource` objects (the netbird provider lacks `private`/`access_groups`). See `docs/5-mesh-access.md`. Public routes rely on the app's own auth (n8n webhook auth, Supabase API keys and JWT).
- **Storage**: Longhorn with S3 backup target
- **DNS**: CoreDNS wildcard for internal hosts (local), Gandi for production

## Common Pitfalls

1. **Terragrunt cache permission denied**: After `make bootstrap`, the `result/` folder is owned by root. Delete it or `chown` to `$USER`.

2. **DNS cache issues**: After recreating VMs, clear Chrome DNS cache at `chrome://net-internals/#dns` or use different `dex_hostname`/`paas_hostname` per environment.

3. **RKE2 restart**: `terragrunt/network/<env>` changes trigger a long RKE2 service restart.

4. **Libvirt on macOS**: Requires `libvirtd` and `virtlogd` launchd daemons (configured in `nixos-darwin/configuration.nix`).

5. **x86_64 builds on Apple Silicon**: Use `make bootstrap-contabo` to start the linux-builder before building x86_64 images.

6. **SOPS decryption failures**: Ensure `SOPS_AGE_KEY` and `SOPS_AGE_RECIPIENTS` are set (exported automatically in `nix develop` shellHook from `~/.ssh/id_ed25519` via `ssh-to-age`; `paas tg` also derives them itself).

6b. **Never `darwin-rebuild switch` from k3s-paas standalone**: without the wrapper, `mkDarwinSystem` falls back to `sops-defaults/darwin.yaml` — *placeholder* values that would activate fake API keys onto the real machine. Always bootstrap via `make bootstrap` (delegates to `../secrets`, which injects the real `darwin.yaml` via `secretsSopsFile` and builds the sibling working tree via `--override-input`). Likewise never author secrets under `./secrets` — it is a symlink to `../secrets`, the single authoring copy.

7. **Service in the linux-builder VM unreachable from macOS**: Two separate causes, both required. (a) SLiRP only forwards the `virtualisation.forwardPorts` list — use the guest's `vmnet-shared` address from `linux-builder-ip` instead of trying to add forwards. (b) A container published on `127.0.0.1:PORT:PORT` is bound to guest loopback and stays unreachable over vmnet; publish on the wildcard (`PORT:PORT`). See [Linux builder VM networking](#linux-builder-vm-networking).

8. **`darwin-rebuild switch` fails with "path … does not exist" for a new `.nix` file**: the flake only sees git-tracked files. `git add` the new module before switching.

9. **`docker compose build` fails with `fork/exec ~/.docker/cli-plugins/docker-buildx: no such file or directory`**: a dangling user-level plugin symlink is shadowing the Nix-provided plugin. Delete it — see [Docker CLI plugins come from Nix](#linux-builder-vm-networking).

10. **Local paas apply must never manage the GitHub org**: `tf-root-paas` has `enable_github_integration` (default `true` for contabo). `paas/local/env.hcl` sets it `false` — the wrapper points at the same real org as prod, and `repo_secrets`/`repo_variables` have no env prefix, so a local apply would overwrite prod repo secrets with local values (kube.test CA, local dex client, minioadmin S3). If a local wrapper's state still tracks `github_actions_*` resources from a pre-gate run, the next gate-off apply DESTROYS them on GitHub. Forget them first: strip the resources from `secrets/terragrunt/.terragrunt/local/paas/local/terraform.tfstate` (or `terragrunt state rm` each) before switching the gate off. Restore prod values with the contabo state: `(cd secrets && ./paas tg paas/contabo apply -auto-approve -replace=<each github_actions_secret address>)` (secrets are write-only; a plain apply sees no drift).

11. **Fresh local cluster: apiserver structured authn must be phased**: `paas.kube.apiserverOidcAuthn` wires `--authentication-config` to `https://dex.<domain>`. On a fresh node dex does not exist yet and a failing OIDC authenticator rejects ALL pod service-account tokens (rke2-canal CrashLoop, `error getting ClusterInformation: unauthorized`, node NotReady). `paas reset` therefore deploys network with the `deploy-bootstrap` flake attr (flag off), applies paas, then re-deploys `deploy` — the rke2 restart trigger in `nixos/deploy.nix` reloads the apiserver. Local also embeds the pebble root CA (`nixos/pebble-root-ca.pem`) into the jwt issuer `certificateAuthority`; refresh it with `curl -sk https://192.168.2.1:15000/roots/0 > nixos/pebble-root-ca.pem` after a pebble CA rotation.

12. **`cluster-domain` must stay explicit in the rendered rke2 config**: the initial image boots rke2 with `cluster-domain: <dns.name>`; if the deploy template omits it the apiserver falls back to `cluster.local` while kube-controller-manager keeps minting tokens with `svc.<dns.name>` → `invalid bearer token` for every pod (CNI sandboxes stuck `ContainerCreating`).

13. **NixOS deploy may need a reboot (switchInhibitors)**: some generation changes refuse a live `switch-to-configuration` — e.g. dbus→broker (nixpkgs 26.11) fails the pre-switch `switchInhibitors` check. `tf-modules-nix/deploy` handles this automatically: on switch failure it retries via `nixos-rebuild boot` + remote reboot + wait-for-ssh + a confirming no-op switch. Expect ~5 min node downtime (single-node cluster down) the first time such a generation lands in an env; the local env will hit the same dbus cutover as contabo did.

14. **Mermaid in the docs is Mermaid 9.3.0, rendered in the browser**: `mkdocs-material==9.0.6` has no bundled Mermaid; it loads `mermaid@9.3.0` from unpkg when a page contains a `mermaid` fence (`pymdownx.superfences` custom fence in `mkdocs.yml`). Diagram syntax must therefore stay 9.3-compatible: no `~~~` invisible links, no `architecture-beta`/`block-beta`, no reverse arrows (`a <== b`). The architecture diagram in `docs/index.md` (converted from the StarUML source `docs/images/archi.mdj`) uses rank hints written as plain `---` links hidden by `linkStyle <edge index> stroke:transparent` — renumber that index whenever an edge is added or removed. The page sets `hide: toc` and `docs/stylesheets/extra.css` drops the empty toc sidebar that 9.0.6 would otherwise keep (242px), so the diagram gets the full content width.

15. **`networking.firewall.extraInputRules` is a silent no-op with the iptables backend**: this repo runs iptables-nft (`networking.nftables.enable` stays false), and `extraInputRules` is only honoured by the nftables backend. Express rules with `networking.firewall.extraCommands` in iptables syntax and end them with `-j nixos-fw-accept` so they land before the final refuse rule — `nixos/contabo.nix` does this for the pod/service CIDR access to 6443 and 10250.

16. **`sops-install-secrets.service` does not exist in this repo**: `sops.useSystemdActivation` is false, so secrets are installed by the activation scripts `setupSecrets` / `setupSecretsForUsers`, re-run at every boot and every `nixos-rebuild switch`. Never put that unit name in `After=`/`Requires=` or `login.systemdDependencies` (a `Requires=` on a missing unit fails the transaction); order activation scripts with `lib.stringAfter [ "setupSecrets" ]` instead (the SSH gate does).

17. **A secret-value-only deploy never reaches the node without the `changed_secrets` trigger**: SOPS secrets live at a runtime path (`sops.defaultSopsFile`, `validateSopsFiles = false`), so a value-only rotation does not change the toplevel derivation and `tf-modules-nix/deploy` would skip `nixos-rebuild switch`. `terraform_data.deploy.triggers_replace` includes `data.local_sensitive_file.encrypted_secrets.content` for this reason — removing it silently drops rotated secrets (e.g. `sshAllowlist`).

18. **Dex is the only kube login method**: `enable_dex` must stay true. Do not disable Dex or `paas.kube.apiserverOidcAuthn` while enabling the mesh: the admin UIs move to NetBird, but people and CI keep authenticating through Dex. GitHub-hosted runners join NetBird with the ephemeral `NETBIRD_SETUP_KEY`, then use `setup-kube-dex` (Dex token exchange).

19. *(Removed 2026-12-13: the admin-host source-IP allowlist was deleted — NetBird identity is the gate. Historical note: unknown ingress-nginx annotation keys are silently ignored, which is why the old gate sent both `allowlist-source-range` and its `whitelist-source-range` alias.)*

20. **supabase's chart Ingress rewrites everything to `/` unless overridden**: the chart default annotation `nginx.ingress.kubernetes.io/rewrite-target: /` must be set to `null`, or every request to the public API lands on Studio. Its Kong Service is `supabase-supabase-kong` (release + `nameOverride`), not `supabase-kong`; and the values key is `ingress.className` (`class` is ignored).

21. **The prod firewall lists live in two files**: `nixos/contabo.nix` (global lists + the CIDR `extraCommands`) and `nixos/contabo-master-0.nix` (`interfaces.ens18.allowedTCPPorts`). `lib.mkForce` replaces a list, and `interfaces.<name>.*` only adds, so both files must be edited together whenever 6443 enters or leaves the public surface. Leave `nixos/configuration.nix` alone: the local VM reaches its own apiserver through that list.

22. **Apply the paas layer before the apps layer after a pin bump**: `tf-root-apps` takes `enable_mesh` from the paas layer output and validates it true. An apps apply against a paas state that predates the reverse-proxy path must fail instead of deploying admin UIs with no gate. (History: this gate was `admin_ingress_class`, before that `admin_ingress_annotations`, before that `oauth2_proxy_ingress_annotations` — all removed.)

23. **The admin UIs have a single gate**: NetBird identity via the reverse proxy. `enable_mesh` must stay `true` and requires both `netbird_api_token` and `netbird_proxy_token` (validations reject otherwise). The operator, internal ingress, `admin_ingress_class` plumbing, `paas-admin` group/policy and supabase `mesh_host` were removed 2026-12-13; n8n `mesh_host` stays required (it pins `editorBaseUrl`). The CI setup key (`netbird_setup_key.ci`) needs an existing NetBird group `ci`: Terraform reads it, it does not create it. While the group is missing, the paas plan stops with `Error: No match` on `data.netbird_group.ci`; create the group by hand.

24. **Reverse-proxy first apply: token, then cluster, then services**: the proxy token is `restful_operation.proxy_token` (magodo/restful 0.26.0, `use_sensitive_output`), NOT `restful_resource`: `plain_token` exists only in the POST response, and `restful_resource` always reads back after create/update (the list model has no `plain_token`, so the value is silently lost). The operation never reads back, so the token persists in state; rotation = taint the operation. `sensitive_output` is a dynamic type: attribute access fails while unknown, so a fresh state needs `-target=restful_operation.proxy_token` first, then the full apply. The account cluster only appears in `netbird_reverse_proxy_clusters` after the proxy pod connects; the data source `depends_on` the proxy module so a fresh state defers the read to apply time, and the service precondition fails loudly if the cluster is missing (check the pod: token, `NB_PROXY_DOMAIN`, management connection). Services are `restful_resource` (the netbird provider has no `private`/`access_groups` fields): dashboard edits are overwritten on the next apply, not merged. Operator peer membership is code-managed via `netbird_ops_peers` (NetBird Cloud has no GitHub IdP group sync). Prod: import a hand-made mesh zone/ops group instead of creating. Off-mesh `*.mesh` requests cannot resolve (private DNS) or get 403, never an admin page. Runbook: `docs/5-mesh-access.md`.

25. **Ghost public controller pod**: a pod whose container is gone from containerd while kubelet still reports `Running` (empty `CNI-HOSTPORT-DNAT` chain) refuses node :443 — force-delete the pod so the daemonset recreates it. Cause unknown; watch for recurrence. (Historical, internal ingress deleted 2026-12-13: a second ingress-nginx needs its own `controller.ingressClassResource.controllerValue` — controllers match IngressClasses by `spec.controller`, not by class name, and `spec.controller` is immutable.)

26. **CoreDNS rollout deadlock on the single node**: the internal-ca CoreDNS ConfigMap change rolls the deployment; the new pod stays `Pending` (required pod anti-affinity, one node) while the old pod hangs `Terminating` (health-plugin lameduck loop). Cluster DNS then refuses connections and every ACME http-01 self-check times out. Fix: `kubectl delete pod -n kube-system <old-coredns-pod> --force --grace-period=0`; the replacement schedules and the challenges clear on their next retry.

27. **Stuck-Terminating longhorn-manager poisons every PVC operation**: the manager pod serves the `longhorn-admission-webhook` Service; when it hangs `Terminating` (same node-level pattern as pitfall 26) the webhook has no endpoints, PVC deletes/patches hang on `pvc-protection`, and every helm install that needs a PVC times out with pods `Pending: persistentvolumeclaim … is being deleted`. Fix: force-delete the manager pod (daemonset recreates, endpoints return), patch the stale PVC finalizers to null, `helm uninstall` any `pending-install` release left by a killed apply, then re-apply. Never retry the install before clearing the PVCs — the retry budget burns on the same symptom.

28. **Local ACME issuance fails while the Mac is a mesh peer**: pebble runs on the Mac, and NetBird private DNS resolves `*.mesh.kube.test` to the proxy IP — so pebble's http-01 validation hits the reverse proxy (502, or another app's HTML) instead of the ingress solver and every challenge goes `invalid`. The in-cluster self-check still passes (CoreDNS rewrite), which makes it look like a solver bug. Permanent fix (coded): the pebble LaunchDaemon passes `-dnsserver 127.0.0.1:53` — the VA resolves through dnsmasq (whose `address=/kube.test/<kube.addr>` wildcard already answers with the ingress IP), bypassing NetBird's scoped-resolver precedence; needs `make bootstrap` to activate. Until then, or to recover a failed issuance: temporarily pin the mesh hostnames to the ingress IP in `/etc/hosts`, clear the backoff (`kubectl patch certificate <cert> -n netbird --subresource=status --type=merge -p '{"status":{"lastFailureTime":null}}'` + delete the invalid Order), wait for Ready, remove the pins. Prod Let's Encrypt validators are public and unaffected — but mesh SANs still need public resolution there (prod TLS decision, handoff §4a).
29. **Windmill needs `windmill_admin`/`windmill_user` roles pre-created**: its early migrations create `windmill_admin WITH BYPASSRLS` inside error-swallowing DO blocks, so a non-superuser connection user silently skips them and the first bare GRANT migration fails (`role "windmill_admin" does not exist`). The windmill module passes upstream `init-db-as-superuser.sql` (idempotent) through the postgres module's `postgres_initdb_scripts`. Bitnami chart 18.x traps: the key is `primary.initdb.scripts` (top-level `initdbScripts` is silently ignored), and scripts need `primary.initdb.user/password/existingSecret` to run as superuser over TCP — otherwise psql auth fails and `postgresql_execute` swallows the error. Init scripts only run on a fresh PGDATA: delete the PVC when adding them to an existing release.
30. **Mesh peers vanish silently; the node key is code-managed**: the proxy's embedded peer is ephemeral — a disconnect (node reboot, pod restart, overnight network reset) deletes it from the account, and the pod can sit `1/1 Running` with a dead management session ("retry silently" in logs, no re-registration). Fix: delete the proxy pod; services follow the account cluster, no Terraform change. The node's SOPS-authored setup key expired the same way (`netbird-wt0-login` fails "setup key is invalid" at boot → `NeedsLogin` → kubectl over mesh dead while direct-IP kubectl still works). The node key is now a reusable, non-expiring `netbird_setup_key.node` in **tf-root-network** (the boot-time consumer; a paas-layer home would cycle network↔paas dependencies), gated by `enable_mesh`. After a key rotation restart `netbird-wt0-login` (it only runs at boot). Re-login creates a NEW peer id/IP — the `kube.mesh` A record (`netbird_dns_record.kube`, paas layer) re-reads it on the next apply. Provider quirk: `data.netbird_peers` returns `ids` only (its `ip` stays null, `hostname` filter matches nothing — filter by `name`); chain `data.netbird_peer` by id for the IP.
31. **Windmill editor websockets do not ride the mesh proxy**: the reverse-proxy service dials `windmill-app.windmill:8000` only, while `/ws/*` (LSP), `/ws_debug/*` (debugger) and `/ws_mp/*` (multiplayer) belong to `windmill-extra:3000`. Through the mesh the app answers the upgrade with its SPA HTML (HTTP 200, `content-type: text/html`), so every browser socket fails with no useful status. Fix (apps layer): `windmill_enable_extra = true` deploys the extra pod and a public `windmill-ws` Ingress (`/ws/` + `/ws_debug/`, `limit-rps 5`, `limit-connections 10`, 3600 s proxy timeouts); the windmill module then sets the instance setting `ws_base_url` to `wss://windmill-ws.<paas_base_domain>` through the windmill API, authenticated by a generated `SUPERADMIN_SECRET` (`random_password` in `tf-root-apps` → `windmill-superadmin` Secret → app pod env + the restful provider Bearer; rotation = taint the password). It is a DB setting: the `WS_BASE_URL` env var does NOT seed it (not in `ENV_SETTINGS`). The settings go through `restful_operation` (their POST answers empty, which the provider tolerates); the `customai` resource goes through a hash-named create-or-update `kubernetes_job_v1` because windmill's resource create/update answer with plain text that no restful resource type can parse (probe-proven, provider v0.26.0 latest). The extra gateway still requires windmill-signed tokens on every route except ping/health, so the public route is not an open debugger; `debugAllowedOrigins` pins the mesh UI origin. `/ws_mp/*` stays dead on Community Edition (`enterprise.enabled`). Probe a handshake with `curl --http1.1` plus Upgrade headers — over HTTP/2 the same request gives a misleading 400.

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
| `service-deployer` | Deploy and operate helm-based Kubernetes services serving direct business cases (n8n, supabase, windmill, listmonk, smtp-relay, postgres, valkey, mongodb, minio) | Add/tune/debug service modules under `tf-modules-services/` and `tf-root-apps`, layer-4 (apps) Terragrunt changes |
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
