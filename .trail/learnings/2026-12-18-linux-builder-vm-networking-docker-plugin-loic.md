---
title: "Linux builder VM networking, docker plugin shadowing, and when bootstrap reloads the VM"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-a59b1163
scope: repo
status: active
src: agent
touches:
  - nixos-darwin/configuration.nix
  - nixos-darwin/home-manager.nix
---

## Decided

- Services in the linux-builder VM are reached via its `vmnet-shared` NIC address, never by adding SLiRP port forwards.
- Docker CLI plugins come from the Nix `docker-plugins` symlink farm; `~/.docker/cli-plugins` must stay empty.
- A builder VM reload only happens when the LaunchDaemon plist content changes — a stale VM after a config edit usually means `make bootstrap` was never run, not a reload bug.

## Watch out

**VM networking.** The Nix `linux-builder` VM runs as a root LaunchDaemon (`org.nixos.linux-builder`) and doubles as the Docker host for project dev stacks. Two NICs:

| NIC | Backend | Address | Reachable from macOS |
|-----|---------|---------|----------------------|
| `eth0` | SLiRP (`-netdev user`) | `10.0.2.15` (NAT) | Only the ports in `virtualisation.forwardPorts`: `31022` (SSH, used by `nix.buildMachines`) and `2375` (Docker API → `DOCKER_HOST`) |
| `eth1` | `vmnet-shared` | `192.168.2.x` via DHCP on host `bridge100` | **Every port**, natively |

SLiRP cannot forward arbitrary ports — `hostfwd` has no wildcard or range form, and QEMU refuses to start the whole VM if any one listed host port is already bound. The `vmnet-shared` NIC solves that with no NixOS rebuild and no port list to maintain.

- Find the guest address with `linux-builder-ip` (reads the DHCP lease for the fixed MAC `de:ad:be:ef:aa:bb`, falling back to `arp`).
- Containers must publish on the guest's **wildcard** address — `"8787:8787"` in compose, *not* `"127.0.0.1:8787:8787"`. A loopback-bound container stays unreachable over vmnet even though the port is open.
- Requires QEMU to run as root, which the LaunchDaemon already does.
- Changing the NIC layout requires recreating the VM disk: `nix.linux-builder.ephemeral` is `false`, so `/var/lib/linux-builder/nixos.qcow2` is reused and the guest config would otherwise not be rebuilt.

**Docker plugin shadowing.** The `docker-client` package wraps the CLI with `DOCKER_CLI_PLUGIN_DIRS` pointing at the Nix farm (`docker-buildx` + `docker-compose`). Docker's **user** plugin dir `~/.docker/cli-plugins` takes *precedence*, so a stale entry there silently shadows the working Nix plugin. Two dead Rancher Desktop symlinks (`docker-{buildx,compose}` → `/Users/loic/.rd/bin/…`) once made every project fail at `fork/exec /Users/loic/.docker/cli-plugins/docker-buildx: no such file or directory` — while `docker compose version` and `docker system info` still worked (compose resolved from Nix; `docker compose build` shells out to buildx, which hit the dead link). Diagnose and fix:

```bash
docker system info --format '{{range .ClientInfo.Plugins}}{{.Name}} -> {{.Path}}{{"\n"}}{{end}}'
for f in ~/.docker/cli-plugins/*; do [ -e "$(readlink "$f")" ] || echo "dangling: $f"; done
```

Delete any dangling entry — the Nix farm is already on the search path. Nothing in this repo recreates those links.

**When `make bootstrap` restarts the builder.** nix-darwin only reloads a LaunchDaemon when its plist content changes (diffs `/run/current-system/Library/LaunchDaemons/org.nixos.linux-builder.plist` against `/Library/LaunchDaemons/…`). The plist embeds the store path of `linux-builder-start`:

| Change | Plist diff? | VM restarted? |
|--------|-------------|---------------|
| Anything inside `nix.linux-builder.config` (QEMU args, guest config, `forwardPorts`) | yes — new `linux-builder-start` path | yes |
| `ephemeral`, `maxJobs`, `workingDirectory`, … | yes | yes |
| Nothing / host-side files only | no | no — stays up |

Confirm a reload by watching for `reloading service org.nixos.linux-builder` in the output and comparing PIDs:

```bash
sudo launchctl list | grep linux-builder          # first column = daemon PID
sudo ps -Ao pid,command | grep '[q]emu-system'    # VM process
```

In the code: `nixos-darwin/configuration.nix` (vmnet NIC, `linux-builder-ip`), `nixos-darwin/home-manager.nix` (`docker-client` wrapper, plugin farm).