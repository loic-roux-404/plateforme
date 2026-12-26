---
title: NetBird account config lives in one k8s-dir module; the catalog and gates stay in the root
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 25, tokens: 131973 }
id: l-0f9b05a4
scope: repo
status: active
src: agent
touches:
  - docs/5-mesh-access.md
  - tf-root-paas/main.tf
  - AGENTS.md
  - docs/10-terraform-modules.md
  - tf-modules-services/supabase/main.tf
  - tf-modules-services/supabase/variables.tf
  - tf-root-apps/main.tf
  - tf-modules-services/supabase/supabase.tftest.hcl
  - ".github/workflows/terraform-apply.yml"
  - docs/12-state-cd.md
---

## Decided
- Extracted all NetBird account resources (ops group, CI setup key + rotation, proxy token, mesh DNS zone/records, restful admin services) from tf-root-paas into tf-modules-k8s/netbird, which nests the unchanged netbird-proxy pod module (n8n->postgres precedent). One module owns the token->pod->cluster->services chain; splitting account config from the pod across two modules would force a token-out/readiness-in interface around that cycle.
- Naming: product name (netbird), k8s dir even though it configures cloud APIs — the pod dependency and the existing netbird-proxy location won over the tailscale-in-cloud precedent. Module vars drop the netbird_ prefix; root vars and wrapper env.hcl unchanged.
- The admin_services catalog (app namespaces, ports, mesh_wide) stays in tf-root-paas; entries carry access = "all" | "ops_ci" | "ops" and the module resolves group ids. App knowledge stays at the composition layer.
- moved blocks in tf-root-paas relocate every resource incl. restful_operation.proxy_token — recreating it would mint a new BYOP token and break the running proxy. Data sources re-read, no move needed. First apply after this change must show moves, zero destroys.
- To identify a peer or inspect account state outside Terraform: capture the PAT into a shell var via `TOKEN=$(printf 'nonsensitive(var.netbird_api_token)\n' | ./paas tg paas/contabo run -- console 2>/dev/null | tail -1 | tr -d '"')`, then curl https://api.netbird.io/api/peers/<id> with `Authorization: Token $TOKEN`. The value never reaches the screen; only non-secret peer metadata is printed.
- ops group membership takes machine names: netbird_ops_peer_names (root) / ops_peer_names (module). data.netbird_peers per name resolves ids at plan time; peers = compact(concat(ids, [one(try(d.ids, []))])) with a precondition: exactly one match per name (0 = not enrolled/renamed, >1 = stale reinstall duplicate). netbird_ops_peers stays as the explicit-id escape hatch. Wrapper paas/contabo env.hcl now lists ["Windows-8-Phone.local" (the Mac, joke hostname), "iPhone-loic.roux.404"].
- Verified against the live API with a data-only scratch terraform (netbird provider + token captured via console): both names resolve to exactly the ids already in ops-prod, so the switch is drift-free.

## Tried and ruled out
- provider "kubernetes" block inside a standalone module .tftest.hcl alongside mock_provider "kubernetes": Duplicate provider block error. kubernetes_manifest builds a REST client during plan even mocked, so a bare mock fails with "cannot create REST client: no client config". Fix: override_resource on module.netbird_proxy[0].kubernetes_manifest.proxy_certificate with override_during = plan.
- Passing enabled = local.netbird_ci (derived from the sensitive API token) made the module's for_each sensitive -> plan error. Fix at the root: nonsensitive(local.netbird_ci) — the token-is-set bool is not secret (enable_mesh is a public output).
- Asserting the mocked CI key value at plan fails (computed at apply); pin it with override_resource like the ops client secret.
- `netbird peers list`: this CLI build has no peers subcommand.
- `./paas tg <unit> console`: new terragrunt no longer forwards unknown commands — use `run -- console`.
- Plain `var.netbird_api_token` in console: prints the 17-char mask `(sensitive value)`, not the token; wrap in nonsensitive() and capture, never echo.
- Full prod plan with PLATFORM_DIR to verify: fails "Backend configuration changed" in the network dependency — source-mode switch makes a fresh terragrunt cache dir mid-S3-state-migration. Data-only scratch config against the live API verifies the same thing without touching prod backends.
- Test assertion peers == ["id"]: "LHS and RHS values are of different types" under the mock provider; use length + contains.

## Watch out
- Token-first fresh-state recipe is now -target=module.netbird.restful_operation.proxy_token (comment + docs/5-mesh-access.md updated).
- cert-manager ordering now rides the issuer_name expression (module.cert_manager.issuer references the issuer manifest), not a module-wide depends_on; the proxy deployment no longer waits for cert-manager, only the certificate does.
- Gate proofs moved to tf-modules-k8s/netbird/netbird.tftest.hcl (module scope can assert resources directly); root test asserts catalog wiring via module outputs (service_names, proxy_namespace, ci_setup_key).

In the code: tf-modules-k8s/netbird/{main,variables,outputs,terraform}.tf + netbird.tftest.hcl; tf-root-paas/main.tf (module.netbird + 9 moved blocks, catalog access field), paas.tftest.hcl; AGENTS.md test commands; docs/5-mesh-access.md; docs/10-terraform-modules.md regenerated.
- The ops-prod drift on 2026-12-25 was the operator's iPhone (peer dchti1o4fkgc73adlbi0), hand-added for T3 pairing. Fixed by adding it to netbird_ops_peers in the wrapper paas/contabo env.hcl — live group already matched, plan went no-op, no apply needed. Every operator device belongs in that list; apply reverts hand-added peers.

In the code: secrets/terragrunt/paas/contabo/env.hcl netbird_ops_peers (Mac dceid9tkf8rc73c05tt0 + iPhone dchti1o4fkgc73adlbi0).
- Peer name = OS hostname: a hostname change breaks the lookup (plan fails loudly, update the list). Reinstall duplicates fail the precondition until the stale peer is deleted in the dashboard.
- cp -R module into an existing scratch dir nests it (netbird/netbird) — rm -rf the target first; refresh the whole tf-modules-k8s copy when the root gains modules (headlamp).

In the code: tf-modules-k8s/netbird/{main,variables}.tf + netbird.tftest.hcl (ops_peer_names_resolve_to_ids, ambiguous_peer_name_is_rejected), tf-root-paas/variables.tf netbird_ops_peer_names, secrets/terragrunt/paas/contabo/env.hcl, docs/5-mesh-access.md.
