---
title: "Builder VM store zombies need whole-island delete, and qcow2 compact needs zero-fill"
author: Loic-roux-404
date: 2026-12-23
branch: main
cost: { minutes: 1, tokens: 1709 }
id: l-b9c1c834
scope: repo
status: active
src: agent
touches:
  - nixos-darwin/configuration.nix
---

## Decided
- A hard reboot can leave the linux-builder guest nix store with paths marked valid in the DB but missing on disk (537 found). `nix store optimise` dies on the first one ("getting status ... No such file or directory") and `nix-collect-garbage` silently skips them, even unreachable and after a reboot.
- Fix: enumerate zombies (`nix path-info --all | while read p; do [ -e "$p" ] || echo "$p"; done`), then delete the WHOLE set in ONE call: `xargs nix-store --delete < missing`. Per-path deletes stall on cyclic referrer islands (glibc ↔ gcc-lib ↔ bash); a single multi-path call computes liveness against the deleted set and drops the island.
- A zombie still referenced by a LIVE path (e.g. a systemd unit in current-system) must be restored, not deleted: fetch its nar from cache.nixos.org by path hash and `nix-store --restore`. /nix/store is mounted read-only — `sudo mount -o remount,bind,rw /nix/store` first, remount ro after.
- Host qcow2 compaction: the builder QEMU drive configured by nix.linux-builder in nixos-darwin/configuration.nix has no discard=unmap, so guest fstrim never shrinks /var/lib/linux-builder/nixos.qcow2, and qemu-img convert alone keeps full size (freed blocks hold stale data). Working recipe: boot guest, `sudo dd if=/dev/zero of=/zero.fill bs=1M` until ENOSPC, sync, rm, sync; bootout the LaunchDaemon; `qemu-img convert -O qcow2` (20G→2.7G); swap with backup kept until boot + container healthy; then delete backup. Adding discard=unmap to the drive args in nix.linux-builder.config would make future fstrims shrink the image live (needs make bootstrap + disk recreate per the NIC-layout rule).

## Tried and ruled out
- `nix store repair`: "operation 'repairPath' is not supported by store 'daemon'".
- `nix store delete --ignore-liveness`: refused while referrers exist, even with sudo.
- Reboot alone: clears runtime roots but GC still skips missing-dir paths.
- qemu-img convert without zero-fill: output stays 20G.

## Watch out
- Check `/run/current-system` closure completeness (`nix-store -q --requisites`) before deleting anything — live closure must have 0 missing.
- `dd` zero-fill needs sudo (builder user cannot write /); docker containers keep running but disk is full for ~20s.
- garmin-mcp container restart policy unless-stopped: comes back on every boot.

In the code: nixos-darwin/configuration.nix (nix.linux-builder config, forwardPorts 31022/2375); builder reached via `ssh -p 31022 builder@localhost`; daemon `sudo launchctl bootout/bootstrap system /Library/LaunchDaemons/org.nixos.linux-builder.plist`; image `/var/lib/linux-builder/nixos.qcow2`.
