---
title: Supabase runtime settings ride REST with the sb_secret key; provider output refs race the helm upgrade
author: Loic-roux-404
date: 2026-12-20
branch: main
cost: { minutes: 2, tokens: 21533 }
id: l-8c31031c
scope: repo
status: active
replaces: l-9e934a4f
src: agent
touches:
  - nixpkgs/litellm-gateway.nix
  - tf-root-apps/main.tf
---

## Decided
- New module tf-modules-services/supabase-config applies runtime Supabase settings via magodo/restful: Dex custom OIDC provider (restful_resource, identifier MUST be "custom:dex", GET/PUT/DELETE by identifier, write_only_attrs=["client_secret"] because GoTrue serializes it json:"-"), storage buckets (restful_resource /storage/v1/bucket), pgvector bootstrap (restful_operation POST /pg/query, idempotent SQL). Env-baked settings (SMTP, mailer, rate limits, GitHub OAuth) have NO settings API and stay helm values.
- Studio AI assistant is env-only: OPENAI_API_KEY (chart secret.dashboard.openAiApiKey) + OPENAI_BASE_URL (@ai-sdk/openai env fallback). Studio hardcodes model gpt-6-luna and speaks the Responses API. Gateway alias gpt-6-luna -> custom_openai/kimi-k3.1-pro, fallback deepseek-v4.1-flash. litellm /v1/responses -> chat-completions bridge verified HTTP 200.
- module "supabase_config" in tf-root-apps carries depends_on = [module.supabase]: the restful provider alias only references the module OUTPUT, so without it the REST resources race the helm upgrade, hit the previous Kong (stale key credentials) and fail Create/Operation with 401 on first apply.
- API_EXTERNAL_URL fixed to https://<domain>/auth/v1 (custom OIDC callback = API_EXTERNAL_URL + /callback). New paas-layer Dex static client id "supabase", redirect https://supabase.<domain>/auth/v1/callback, secret reuses the apps-team password.
- Applied to prod 2026-12-20: paas rev (15 add/3 change/1 destroy, incl. buffet-controlpane onboarding), apps rev (supabase helm revision 3 + dex_oidc + pgvector), custom-providers GET 200, vector extension present, Studio env OPENAI_BASE_URL + OPENAI_API_KEY wired.

## Tried and ruled out
- Bearer legacy service JWT against GoTrue: 403 bad_jwt. The module's legacy HS256 keys have RANDOM suffixes, not real HMAC signatures — valid only as Kong apikey credentials (string match). Kong's lua (kong-entrypoint.sh LUA_AUTH_EXPR) swaps apikey/Bearer-sb_ for the real asymmetric ES256 JWT.
- Diagnosing 401s as GoTrue: {"message":"Unauthorized"} with x-kong-request-id is KONG key-auth, not GoTrue (GoTrue errors carry error_code/bad_jwt shapes).
- First apps apply after the helm change failed 401 on both restful resources running in parallel with the release; re-apply after Kong rolled succeeded. Ordering is now explicit (depends_on).

## Watch out
- Kong renders kong.yml from env ONLY at pod start. If the supabase-apikey secret values change without a Kong pod roll, every sb_/asymmetric key 401s while legacy keys keep working. The module's checksum/supabase-apikeys podAnnotations roll it on key changes.
- 2026-12-19: live prod supabase-apikey secret drifted from both helm revisions (state matched rev2) — concurrent operator/session activity. Any helm apply overwrites the live secret with state values; check for in-flight work on prod supabase before applying.
- Gateway image is the nix-built twin: the alias only serves after the litellm-image workflow (push to main touching litellm-gateway.nix) AND a pod restart (:latest pulls Always but the pod does not re-pull on its own).
- Studio AI needs the gateway image rebuilt+pushed before first usefulness; OPENAI_BASE_URL points at the in-cluster Service, no mesh hairpin.
- A duplicate GOTRUE_URI_ALLOW_LIST key in the supabase module env map broke HCL parse; removed.

In the code: tf-modules-services/supabase-config/{main,variables,terraform}.tf + tftest (4 runs), supabase module litellm_base_url/litellm_api_key vars + helm precondition, nixpkgs/litellm-gateway.nix supabaseAliases + fallbackPairs, tf-root-paas static_clients supabase entry (paas.tftest.hcl expects 4 clients), tf-root-apps provider alias + module supabase_config + depends_on + var supabase_buckets. Tests: scratch-copy terraform test; all green (4/4, 5/5, 6/6). Probes: GET /auth/v1/admin/custom-providers 200 with sb_secret apikey via mesh; psql pg_extension vector.
