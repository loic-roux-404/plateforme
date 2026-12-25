---
title: "litellm unstable build breaks on the python 3.14 bump: skip tests on four uncached deps, not an interpreter downgrade"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 23, tokens: 99666 }
id: l-426ff6dc
scope: repo
status: active
src: agent
touches:
  - nixpkgs/litellm-gateway.nix
  - ".agent/scratchpad.md"
---

## Decided
Keep litellm on plain nixpkgs-unstable (1.113.0) and override only its python3Packages set: doCheck=false for podman, opentelemetry-instrumentation-fastapi and anthropic, plus geos (a C library, reached via shapely's `geos` argument, not the python set). All four failures are test-only; litellm itself has no check hook and psycopg already ships doCheck=false. Verified: full package builds and `litellm --version` prints 1.113.0.

## Tried and ruled out
- Switching litellm to python313Packages: dry-run shows 230 local builds (scipy, pythran, ...) versus 8 on the py3.14 path — the old interpreter is no longer the cached one either.
- Fixing deps one failure at a time without --keep-going: nix aborts on the first failing dep, so each cycle reveals only one more failure. --keep-going surfaces them all in one pass.

## Watch out
- Failure causes (2026-12, aarch64-darwin): podman 5.8.0 expects %2F but py3.14 urllib emits lowercase %2f (5 tests); opentelemetry-instrumentation-fastapi 0.64b0 vs newer starlette middleware stack (7 tests; at runtime it logs "Skipping FastAPI instrumentation" and degrades gracefully); anthropic 2.10.0 test_aiohttp_refused_connection_is_not_a_timeout fails in the build sandbox; geos 3.14.1 fails 1/508 ctest (unit-geom-Envelope, float precision).
- Any python-set override forces a local litellm rebuild — its Rust bridge fat-LTO OOMs the linux-builder VM. Fine on the Mac natively; drop the override once nixpkgs fixes these tests.
- Piping `nix build` through `tail` masks the exit code (tail exits 0 on a failed build). Keep the full log in background runs.

In the code: nixpkgs/litellm-gateway.nix, `litellmPkg` override block (shared by the macOS LaunchAgent and the cluster image).
