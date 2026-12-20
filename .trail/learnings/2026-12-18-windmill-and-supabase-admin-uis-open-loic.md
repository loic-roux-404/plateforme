---
title: "Windmill and Supabase admin UIs open to every mesh peer, not just ops/ci"
author: Loic-roux-404
date: 2026-12-18
branch: main
cost: { minutes: 58, tokens: 627544 }
id: l-9cb5ba66
scope: repo
status: active
src: agent
touches:
  - AGENTS.md
  - docs/5-mesh-access.md
  - nixos-darwin/home-manager.nix
  - nixpkgs/windmill-cli.nix
  - tf-root-paas/main.tf
  - tf-root-paas/paas.tftest.hcl
  - tf-root-paas/variables.tf
  - tf-modules-services/windmill/main.tf
  - tf-modules-services/windmill/variables.tf
  - tf-root-apps/main.tf
---

## Decided
Windmill and Supabase Studio reverse-proxy services use NetBird's built-in All group as their only access group: any connected mesh peer passes, no ops/ci membership. The app's own login is the account gate (Supabase keeps Kong basic auth). Longhorn, n8n and LiteLLM keep ops/ci. Operator confirmed the prod apply after seeing the plan (6 in-place changes, nothing destroyed).
Re-enabled password login on contabo Windmill (POST /api/settings/global/disable_password_login {value:false} as superadmin) and pinned disable_password_login=false in the windmill module's instance_settings so every apply re-asserts it. Operator chose 'remove option to disable password login and re-enable it'.
Windmill SSO goes through the existing Dex instance: a new Dex static client (id windmill) and a windmill instance setting 'oauths' keyed 'dex'. Dex keeps admitting only GitHub org members of the ops/apps teams, so apps-team members can sign in; windmill creates each SSO user at first login as a regular user. Operator confirmed the prod apply (paas then apps layer). Password login stays enabled alongside SSO.
Windmill workspace 'admins' gets auto_add=true (edit_auto_invite), so every SSO-created user is inserted as a developer member on their next login. Operator confirmed the prod apply. invite_all stays off (no SMTP) and operator=false (developer role).

## Tried and ruled out
- Empty access_groups with private=true: NetBird API requires at least one group when private=true, so 'no group restriction' must be expressed as the All group.
- make -C secrets tg LAYER=... ARGS=...: the wrapper Makefile has no tg target (AGENTS.md example is stale); use ./paas tg <layer> apply directly.
- Plain paas tg apply without PLATFORM_DIR: sources modules from the locked flake pin, so working-tree edits are silently not applied. PLATFORM_DIR=<plateforme checkout> switches units to the local tree.
- Blaming the NetBird mesh gate: /api/users/email 401 is windmill's own ApiAuthed requirement (source v1.908.1 backend/windmill-api-users/src/users.rs get_email). Direct port-forward to windmill-app gave the identical 401, and / + /api/version returned 200 through the mesh.
- Dumping user tables to diagnose: blocked (PII); global_settings + audit queries were enough.
- Reusing the kubectl ops client: its redirect URIs are localhost-only; each app needs its own Dex client.
- Mapping the apps team to a windmill workspace role: login-time group sync from the IdP groups claim and instance groups are Enterprise Edition only (windmill docs); the instance runs Community Edition.
- Searching windmill source by guessed file paths: many 404s. The SSO entry schema lives in backend/windmill-oauth/src/lib.rs (struct OAuthClient) and setting keys in backend/windmill-common/src/global_settings.rs.
- Group-scoped workspace auto-assignment (instance groups): Enterprise Edition only; the instance is CE.
- Domain-based auto-invite: Windmill Cloud only.
- The teams global setting: not needed once auto_add covers all SSO users (they already passed Dex).

## Watch out
- Mesh DNS zone now distributes to All: every peer resolves all mesh hostnames; resolution is not access, other services still 403.
- Windmill default superadmin (admin@windmill.dev / changeme) must be replaced before prod exposure, since mesh access is no longer group-restricted.

In the code: tf-root-paas/main.tf admin_services mesh_wide flag + data.netbird_group.all; docs/5-mesh-access.md gate tables.
- is_password_login_disabled=true + empty oauth/list_logins = login page with no usable method; whoami/refresh_token/logout all 401 in windmill logs is the signed-out signature.
- The setting reloads asynchronously: right after the POST the flag can still read true; check the DB row and re-poll.
- Nothing in the repo wrote disable_password_login originally (no audit row either) — it was set outside IaC; the pin makes applies revert any dashboard toggle.
- Default superadmin admin@windmill.dev / changeme: with mesh-wide access any peer reaches the password form; replace it on first login.

In the code: tf-modules-services/windmill/main.tf instance_settings disable_password_login=false; DB global_settings table in windmill-postgres.
- windmill 1.908.1 has no issuer/discovery field for a custom SSO entry: give explicit login_config auth_url, token_url, userinfo_url.
- The callback is BASE_URL + /user/login_callback/<oauths key>; BASE_URL is the mesh host, so the browser must be a mesh peer during login.
- The oauths secret makes the whole instance_settings map sensitive: for_each over its keys needs nonsensitive(keys(...)).
- Local env: the windmill pod does not trust the pebble-signed Dex certificate, so the SSO token exchange is expected to fail there (not tested).

In the code: tf-root-paas/main.tf static_clients entry windmill; tf-modules-services/windmill/main.tf oauths entry; tf-root-apps/main.tf selects the client from the paas dex_clients output.
- SSO user creation grants no workspace membership by itself; the UI shows 'You are not a member of any workspace yet. Accept an invitation workspace.' and usage count stays 0.
- Auto-add is instance-wide for the workspace, not per-team: anyone Dex admits (GitHub org ops/apps teams) becomes a developer in admins.
- edit_auto_invite is a POST with no readback: restful_operation pinning the body re-runs only when the body changes.

In the code: tf-modules-services/windmill/main.tf restful_operation.auto_add (POST /w/admins/workspaces/edit_auto_invite {auto_add=true, invite_all=false, operator=false}).
