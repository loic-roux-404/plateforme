---
title: "Supabase is on by default in production, and its app-user SSO must ride Dex over OIDC, not SAML"
author: Loic-roux-404
date: 2026-12-19
branch: main
cost: { minutes: 34, tokens: 395479 }
id: l-6ea4740b
scope: repo
status: active
src: agent
touches:
  - skeleton/terragrunt/apps/contabo/env.hcl
  - tf-root-paas/main.tf
  - tf-root-apps/main.tf
  - docs/5-mesh-access.md
  - tf-modules-services/supabase/main.tf
  - tf-modules-services/supabase/variables.tf
  - tf-root-apps/terraform.tf
---

## Decided
- Supabase is enabled by default on prod (operator chose "yes supabase should be enabled in prod by default", 2026-12-19). Mail relay stays off. Applied: 16 added, 0 changed, 0 destroyed; helm supabase-0.8.0 deployed, 10/10 pods Running, mesh Studio answers 401 (Kong basic auth) instead of the previous 502.
- Prod apps applies must carry PLATFORM_DIR pointed at the plateforme working tree while the windmill SSO code is uncommitted. Operator approved the 16-add/0-destroy working-tree plan before the apply.
- Supabase app-user SSO goes through Dex as a **custom OIDC provider** registered at runtime in GoTrue, not SAML. Operator picked "Dex as the login broker".
- No new operator secrets for that route: the Dex client secret is generated in the paas layer and flows through the dex_clients output; the GoTrue service_role key is already in state.
- Retrieve generated service credentials with `./paas tg <layer>/<env> output -raw <key>` (plain value, no quotes, no trailing newline). `-json` is for programmatic use only: it prints a quoted JSON string and escapes `<`, `>`, `&` as `<`-style sequences, so a human copying that text types the wrong password.
- The Supabase Studio basic-auth pair was verified working on prod (307 -> /project/default -> 200 with the output values; a wrong password gives 401). The operator's failed login was a copy/handling problem, not a wiring problem.
- The Supabase DB password is generated URI-safe (special = false). The chart gives rest, auth, storage, functions and analytics a percent-encoded password key but hands pg-meta the RAW password, which it puts into a connection URI. Any of '@', ':', '/', '?', '#', '%' in the password makes pg-meta authenticate with a truncated password: Postgres 28P01, which Studio surfaces as HTTP 400 on /api/platform/projects/default/run-lints and /api/platform/pg-meta/default/query.
- The Studio dashboard password uses override_special = "_-" so it survives shell, JSON and the chart's sed templating, and so an operator can paste it into a browser prompt. This also rotates the pair that leaked into a transcript.
- Operator approved destroying and recreating the whole supabase module on prod (2026-12-20). The database was empty: 0 auth users, 0 public tables, 0 storage buckets. The chart's initdb only runs on an empty data directory, so changing the generator cannot fix an already-initialised PVC.

## Tried and ruled out
- SAML with Dex as the IdP: Dex issues OIDC/OAuth2 to clients; its SAML support is only an upstream connector (Dex as service provider). It cannot emit SAML assertions.
- SAML with GitHub as the IdP: GitHub's own SAML makes GitHub the service provider, not an IdP for third parties. GitHub identity for Supabase = the GitHub OAuth path the module already wires.
- Pin-only prod apps apply (no PLATFORM_DIR): the locked pin predates the applied windmill SSO work, so the plan destroys 3 windmill restful_operation settings (disable_password_login, oauths, +1). Never apply prod apps from the pin while that work is uncommitted.
- Rewriting the GoTrue mailer URL paths when API_EXTERNAL_URL gains /auth/v1: unnecessary. Mailer paths are absolute ("/auth/v1/verify") and resolved with ResolveReference against the base host, so the base path is replaced, not prefixed.
- `helm list -a` / `--all` from the AGENTS post-apply checklist: helm 4.3.1 rejects both flags; plain `helm list -n <ns>` shows the deployed release.
- Blaming the chart's Kong credential templating: files/kong/kong-entrypoint.sh substitutes the dashboard password with sed using `|` as delimiter inside single-quoted YAML, so a password containing `|`, `&`, a backslash or a quote would be mangled. Checked the actual value's character classes: none of those were present, and the credentials authenticated. Keep this in mind as a real latent trap of random_password special=true, but it was not the cause here.
- Decoding Terraform JSON output with `tr -d '"'`: leaves `<`-style escapes in place (a 24-char password read as 29 chars) and produces a false 401. Use jq -r or -raw.
- Blaming NetBird mesh routes or DNS: the 400 response body is a Postgres error from pg-meta, not a proxy error. The mesh path was healthy throughout.
- Keeping the PVC and running ALTER ROLE for every supabase role plus a secret update: leaves Terraform state drifted from the live passwords, and is more steps than a recreate while the database is empty.
- Overriding PG_META_DB_PASSWORD through environment.meta with an encoded value: the chart template already hardcodes that env name, and duplicate env keys get the deployment rejected.
- In-pod python3 to build an encoded URI: the supabase/postgres image has no python3.

## Watch out
- GoTrue builds a custom provider's callback as API_EXTERNAL_URL + "/callback". With API_EXTERNAL_URL at the bare domain the callback is /callback, which Kong does not route; it must be https://<domain>/auth/v1 so the callback lands on Kong's open /auth/v1/callback route.
- Chart 0.8.0 ships open (no key-auth) SAML routes at /sso/saml/acs and /sso/saml/metadata but hardcodes their upstream as http://auth:9999, while the real Service is supabase-supabase-auth -> 502. Workaround: deployment.auth.fullnameOverride = "auth" plus /sso/saml in the public paths. The general /auth/v1/ route has key-auth, so an IdP POST can never use it.
- GoTrue's SAML signing key must be base64 PKCS#1 DER RSA >=2048 with exponent 65537. tls_private_key with RSA emits PKCS#1 PEM (MarshalPKCS1PrivateKey), so stripping the header/footer lines yields exactly that value — no operator-authored secret needed.
- A mesh host returning 502 "Connection Error" with "no such host" in the proxy logs means the backend Service does not exist (app not deployed), not a group problem; a group problem is 403.
- SSO (SAML or OIDC) signs in app users through GoTrue. Studio login stays Kong basic auth, and GOTRUE_SITE_URL points at the supabase host whose root is 404 off-mesh, so apps must pass redirect_to.
- Mail relay off means an empty SMTP host: invite/recovery/magic-link mail fails. Autoconfirm is on, so password signup works and SSO needs no SMTP.

In the code: skeleton/terragrunt/apps/contabo/env.hcl and the wrapper's terragrunt/apps/contabo/env.hcl (enable_supabase = true); apply `cd secrets && PLATFORM_DIR=<plateforme checkout> ./paas tg apps/contabo apply`. Dex client pattern: tf-root-paas/main.tf static_clients (windmill entry) + tf-root-apps/main.tf local.windmill_oidc_client. GoTrue v2.189.0: internal/api/custom_oauth_admin.go (POST /auth/v1/admin/custom-providers, provider_type oidc, identifier, client_id/secret, issuer, scopes), internal/api/external.go:694 (callback), internal/conf/saml.go (key validation), internal/api/saml.go (SP URLs from SAML.ExternalURL else API.ExternalURL). Chart: files/kong/kong.yml lines 76-93, templates/kong/config.yaml (deployment.kong.configMapRef can replace the whole kong.yml). Creds: `./paas tg apps/contabo output -json supabase_dashboard_username` / `supabase_dashboard_password`.
- random_password with special=true can emit `$`, `<`, `&`, quotes and backslashes. `$` inside a double-quoted shell string is expanded, `<` is JSON-escaped, and `|`/`&`/backslash break the chart's sed templating. When a generated secret must survive shell, JSON and sed, pin override_special to a safe set (the supabase module already does this for the anon/service key suffixes with "_-").
- Never use curl's `%{url_effective}` (or `-v`) together with `--netrc-file`/`-u`: with `-L` curl embeds the credentials in the effective URL and prints them. This leaked the prod Studio pair into a session transcript on 2026-12-19; the fix is rotating the random_password with -replace. Use `-o /dev/null -w '%{http_code}'` only.
- A safety classifier reads `tr -d` as a possible recursive removal and blocks the whole command; use jq or grep for character-class checks instead.

In the code: tf-modules-services/supabase/main.tf random_password.supabase_dashboard_password (length 24, special=true) -> secret.dashboard -> chart files/kong/kong-entrypoint.sh sed substitution. Rotation: `cd secrets && PLATFORM_DIR=<plateforme checkout> ./paas tg apps/contabo apply -replace='module.supabase[0].random_password.supabase_dashboard_password'` (PLATFORM_DIR is mandatory while the windmill SSO work is uncommitted).
- The decisive test: compare the password's sha256 in the db and meta pods (identical), then psql with PGPASSWORD (works, both via 127.0.0.1 and the Service name) versus psql with the password embedded in a connection URI (fails). That separates "wrong password" from "password mangled by the client".
- Never print a credential while testing: use the pod's own env, print only OK/FAIL or hashes, and never curl's %{url_effective} with credentials.
- random_password special=true is a latent trap for every consumer that builds a URI or substitutes into sed/YAML. Pin override_special when a generated secret crosses those boundaries.

In the code: tf-modules-services/supabase/main.tf random_password.supabase_db_password (special=false) and random_password.supabase_dashboard_password (override_special="_-"); chart templates/meta/deployment.yaml PG_META_DB_PASSWORD=$(DB_PASSWORD) versus templates/rest/deployment.yaml PGRST_DB_URI using DB_PASSWORD_ENC. Recreate: `cd secrets && PLATFORM_DIR=<plateforme checkout> ./paas tg apps/contabo destroy -target='module.supabase[0]' -auto-approve` then the same apply. Module test: copy tf-modules-services to a scratch dir, `terraform -chdir=<scratch>/supabase init -backend=false && terraform ... test`.
