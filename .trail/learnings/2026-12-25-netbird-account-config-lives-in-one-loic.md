---
title: NetBird account config lives in one k8s-dir module; the catalog and gates stay in the root
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 3, tokens: 59543 }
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
---

## Decided
- Extracted all NetBird account resources (ops group, CI setup key + rotation, proxy token, mesh DNS zone/records, restful admin services) from tf-root-paas into tf-modules-k8s/netbird, which nests the unchanged netbird-proxy pod module (n8n->postgres precedent). One module owns the token->pod->cluster->services chain; splitting account config from the pod across two modules would force a token-out/readiness-in interface around that cycle.
- Naming: product name (netbird), k8s dir even though it configures cloud APIs — the pod dependency and the existing netbird-proxy location won over the tailscale-in-cloud precedent. Module vars drop the netbird_ prefix; root vars and wrapper env.hcl unchanged.
- The admin_services catalog (app namespaces, ports, mesh_wide) stays in tf-root-paas; entries carry access = "all" | "ops_ci" | "ops" and the module resolves group ids. App knowledge stays at the composition layer.
- moved blocks in tf-root-paas relocate every resource incl. restful_operation.proxy_token — recreating it would mint a new BYOP token and break the running proxy. Data sources re-read, no move needed. First apply after this change must show moves, zero destroys.

## Tried and ruled out
- provider "kubernetes" block inside a standalone module .tftest.hcl alongside mock_provider "kubernetes": Duplicate provider block error. kubernetes_manifest builds a REST client during plan even mocked, so a bare mock fails with "cannot create REST client: no client config". Fix: override_resource on module.netbird_proxy[0].kubernetes_manifest.proxy_certificate with override_during = plan.
- Passing enabled = local.netbird_ci (derived from the sensitive API token) made the module's for_each sensitive -> plan error. Fix at the root: nonsensitive(local.netbird_ci) — the token-is-set bool is not secret (enable_mesh is a public output).
- Asserting the mocked CI key value at plan fails (computed at apply); pin it with override_resource like the ops client secret.

## Watch out
- Token-first fresh-state recipe is now -target=module.netbird.restful_operation.proxy_token (comment + docs/5-mesh-access.md updated).
- cert-manager ordering now rides the issuer_name expression (module.cert_manager.issuer references the issuer manifest), not a module-wide depends_on; the proxy deployment no longer waits for cert-manager, only the certificate does.
- Gate proofs moved to tf-modules-k8s/netbird/netbird.tftest.hcl (module scope can assert resources directly); root test asserts catalog wiring via module outputs (service_names, proxy_namespace, ci_setup_key).

In the code: tf-modules-k8s/netbird/{main,variables,outputs,terraform}.tf + netbird.tftest.hcl; tf-root-paas/main.tf (module.netbird + 9 moved blocks, catalog access field), paas.tftest.hcl; AGENTS.md test commands; docs/5-mesh-access.md; docs/10-terraform-modules.md regenerated.
