---
title: Supabase runtime settings ride REST with the sb_secret key; Kong holds stale credentials until its pod rolls
author: Loic-roux-404
date: 2026-12-19
branch: main
cost: { minutes: 54, tokens: 157996 }
id: l-9e934a4f
scope: repo
status: active
src: agent
touches:
  - tf-modules-services/supabase-config/terraform.tf
  - tf-modules-services/supabase-config/variables.tf
  - tf-modules-services/supabase-config/main.tf
  - tf-modules-services/supabase-config/supabase-config.tftest.hcl
  - tf-modules-services/supabase/main.tf
  - tf-modules-services/supabase/variables.tf
  - tf-root-paas/main.tf
  - tf-root-apps/main.tf
  - tf-root-apps/terraform.tf
  - tf-root-apps/variables.tf
---

## Decided
- New module tf-modules-services/supabase-config applies runtime Supabase settings via magodo/restful: Dex custom OIDC provider (restful_resource, identifier MUST be "custom:dex", GET/PUT/DELETE by identifier, write_only_attrs=["client_secret"] because GoTrue serializes it json:"-"), storage buckets (restful_resource /storage/v1/bucket), pgvector bootstrap (restful_operation POST /pg/query, idempotent SQL). Env-baked settings (SMTP, mailer, rate limits, GitHub OAuth) have NO settings API and stay helm values.
- Studio AI assistant is env-only: OPENAI_API_KEY (chart secret.dashboard.openAiApiKey) + OPENAI_BASE_URL (@ai-sdk/openai env fallback). Studio hardcodes model gpt-6-luna and speaks the Responses API. Gateway alias gpt-6-luna -> custom_openai/kimi-k3.1-pro with fallback deepseek-v4.1-flash (operator chose kimi k3 + deepseek flash). litellm /v1/responses -> chat-completions bridge verified HTTP 200 on prod.
- restful provider alias "supabase" in tf-root-apps consumes module.supabase output (sb_secret_ key as apikey header + Bearer). No cycle: the supabase module itself never uses the restful provider.
- API_EXTERNAL_URL fixed to https://<domain>/auth/v1 (custom OIDC callback = API_EXTERNAL_URL + /callback). New paas-layer Dex static client id "supabase", redirect https://supabase.<domain>/auth/v1/callback, secret reuses the apps-team password.

## Tried and ruled out
- Bearer legacy service JWT against GoTrue: 403 bad_jwt. The module's legacy HS256 keys have RANDOM suffixes, not real HMAC signatures — they are valid only as Kong apikey credentials (string match). Kong's lua (kong-entrypoint.sh LUA_AUTH_EXPR) swaps apikey/sb_ Bearer for the real asymmetric ES256 JWT; GoTrue/PostgREST only accept the asymmetric or a real signed JWT.
- Diagnosing the 401s as GoTrue: the body {"message":"Unauthorized"} with x-kong-request-id header is KONG key-auth rejecting an unregistered key, not GoTrue. GoTrue errors carry error_code/bad_jwt shapes.

## Watch out
- Kong renders kong.yml from env ONLY at pod start. If the supabase-apikey secret values change without a Kong pod roll, every sb_/asymmetric key 401s while legacy keys keep working. The working tree adds checksum/supabase-apikeys podAnnotations to roll Kong — releases applied without it leave this trap.
- 2026-12-19: live prod supabase-apikey secret values drifted from BOTH helm revisions (hash-compared secretKey/publishableKey/asym service JWT) while terraform state matches rev2 — concurrent operator/session activity on prod supabase. The next helm apply overwrites the live secret with state values; confirm with the operator before applying.
- A duplicate GOTRUE_URI_ALLOW_LIST key in the supabase module env map (working tree, pre-implementation) would fail HCL parse; removed.
- Studio AI needs the gateway image rebuilt+pushed (litellm-image workflow) before the alias serves; OPENAI_BASE_URL points at the in-cluster Service, no mesh hairpin.

In the code: tf-modules-services/supabase-config/{main,variables,terraform}.tf + tftest (4 runs), supabase module litellm_base_url/litellm_api_key vars + helm precondition, nixpkgs/litellm-gateway.nix supabaseAliases + fallbackPairs, tf-root-paas static_clients supabase entry (paas.tftest.hcl now expects 4 clients), tf-root-apps provider alias + module supabase_config + var supabase_buckets. Tests: scratch-copy terraform test per AGENTS; all green (4/4, 5/5, 6/6).
