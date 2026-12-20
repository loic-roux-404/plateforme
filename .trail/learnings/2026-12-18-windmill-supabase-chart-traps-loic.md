---
title: "Windmill and Supabase chart traps: DB roles, editor websockets, and ingress rewrites"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-5977894c
scope: repo
status: active
src: agent
touches:
  - tf-modules-services/windmill/main.tf
  - tf-modules-services/postgres/main.tf
  - tf-modules-services/supabase/main.tf
  - tf-root-apps/main.tf
---

## Decided

- Windmill DB roles are pre-created via upstream `init-db-as-superuser.sql` passed through the postgres module's `postgres_initdb_scripts`.
- Windmill editor websockets ride a public `windmill-ws` Ingress to the extra pod (`windmill_enable_extra = true`), not the mesh proxy; `ws_base_url` is set through the windmill API, not env.
- Supabase's chart ingress rewrite annotation is nulled so the public API does not land on Studio.

## Watch out

**Windmill needs `windmill_admin`/`windmill_user` roles pre-created**: its early migrations create `windmill_admin WITH BYPASSRLS` inside error-swallowing DO blocks, so a non-superuser connection user silently skips them and the first bare GRANT migration fails (`role "windmill_admin" does not exist`). Bitnami chart 18.x traps: the key is `primary.initdb.scripts` (top-level `initdbScripts` is silently ignored), and scripts need `primary.initdb.user/password/existingSecret` to run as superuser over TCP — otherwise psql auth fails and `postgresql_execute` swallows the error. Init scripts only run on a fresh PGDATA: delete the PVC when adding them to an existing release.

**Windmill editor websockets do not ride the mesh proxy**: the reverse-proxy service dials `windmill-app.windmill:8000` only, while `/ws/*` (LSP), `/ws_debug/*` (debugger) and `/ws_mp/*` (multiplayer) belong to `windmill-extra:3000`. Through the mesh the app answers the upgrade with its SPA HTML (HTTP 200, `content-type: text/html`), so every browser socket fails with no useful status. Fix (apps layer): `windmill_enable_extra = true` deploys the extra pod and a public `windmill-ws` Ingress (`/ws/` + `/ws_debug/`, `limit-rps 5`, `limit-connections 10`, 3600 s proxy timeouts); the windmill module sets the instance setting `ws_base_url` to `wss://windmill-ws.<paas_base_domain>` through the windmill API, authenticated by a generated `SUPERADMIN_SECRET` (`random_password` in `tf-root-apps` → `windmill-superadmin` Secret → app pod env + the restful provider Bearer; rotation = taint the password). It is a DB setting: the `WS_BASE_URL` env var does NOT seed it (not in `ENV_SETTINGS`). The settings go through `restful_operation` (their POST answers empty, which the provider tolerates); the `customai` resource goes through a hash-named create-or-update `kubernetes_job_v1` because windmill's resource create/update answer with plain text that no restful resource type can parse (probe-proven, provider v0.26.0 latest). The extra gateway still requires windmill-signed tokens on every route except ping/health, so the public route is not an open debugger; `debugAllowedOrigins` pins the mesh UI origin. `/ws_mp/*` stays dead on Community Edition (`enterprise.enabled`). Probe a handshake with `curl --http1.1` plus Upgrade headers — over HTTP/2 the same request gives a misleading 400.

**Supabase's chart Ingress rewrites everything to `/` unless overridden**: the chart default annotation `nginx.ingress.kubernetes.io/rewrite-target: /` must be set to `null`, or every request to the public API lands on Studio. Its Kong Service is `supabase-supabase-kong` (release + `nameOverride`), not `supabase-kong`; and the values key is `ingress.className` (`class` is ignored). Chart majors move schemas (supabase 0.5→0.8: env maps→`{name,value}` lists).

In the code: `tf-modules-services/windmill/main.tf`, `tf-modules-services/postgres` (initdb scripts), `tf-modules-services/supabase/main.tf`, `tf-root-apps/main.tf` (SUPERADMIN_SECRET, extra flag).