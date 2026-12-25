---
title: "Supabase storage rides in-chart MinIO; Chainguard free images pin by digest, not dated tags"
author: Loic-roux-404
date: 2026-12-25
branch: main
cost: { minutes: 52, tokens: 372186 }
id: l-175702fb
scope: repo
status: active
src: agent
touches:
  - ".agent/scratchpad.md"
  - tf-modules-services/supabase/main.tf
  - tf-root-apps/variables.tf
  - tf-root-apps/main.tf
  - tf-modules-services/supabase/supabase.tftest.hcl
  - tf-modules-services/supabase-config/supabase-config.tftest.hcl
  - tf-modules-services/supabase/variables.tf
  - tf-modules-services/supabase-config/main.tf
  - AGENTS.md
  - docs/10-terraform-modules.md
---

## Decided
- P1 bronze lakehouse storage: enable the supabase chart's in-chart MinIO (deployment.minio.enabled=true) so storage-api switches file→s3. Safe only while storage holds 0 objects — the switch copies nothing; later it needs mc mirror.
- Chainguard free tier (cgr.dev/chainguard/minio, minio-client) publishes ONLY latest/latest-dev plus .sig/.att tags — no dated or version tags exist (registry tags/list verified 2026-12-25). Pin by digest instead: image tag "latest@sha256:…" (valid name:tag@digest ref, multi-arch index amd64+arm64).
- Enabling the supabase chart MinIO backend on prod (apps/contabo) needed three fixes beyond the values wiring, found only at apply time:
  1. MinIO crashloop: Chainguard minio runs UID/GID 65532, fresh Longhorn ext4 is root:root 755. Set deployment.minio.podSecurityContext.fsGroup=65532 so the kubelet chowns the volume.
  2. S3 SignatureDoesNotMatch: Kong overwrites X-Forwarded-Port with its proxy port (8000); storage canonicalizes host as domain:8000 while clients sign the bare host. Set environment.storage STORAGE_PUBLIC_URL=https://<domain> — v1.60.4 getHostHeader prefers publicUrl.host.
  3. S3 AccessDenied ERR_JWS_SIGNATURE_VERIFICATION_FAILED: storage's S3 path verifies SERVICE_KEY as a JWT (verifyJWT). The module's legacy HS256 keys had a RANDOM suffix, valid only as opaque Kong keyauth strings. auth-keys.js now emits real HMAC-signed anonKeyHs256/serviceKeyHs256; main.tf uses them.

## Tried and ruled out
- "Pin image.minio.tag to a dated Chainguard tag" from the feasibility plan: impossible on the free tier; digest pin achieves the same anti-drift goal.
- Docker repro of the minio crash: inconclusive — the image /data is 777 and docker volume-init copies that ownership into the volume, masking the root-owned-PVC failure. Confirm via the live pod instead.
- curl --aws-sigv4 and aws-cli both gave SignatureDoesNotMatch before fix 2 — not a client quirk.

## Watch out
- Chart 0.8.0 storage template HARDCODES STORAGE_BACKEND, GLOBAL_S3_ENDPOINT, GLOBAL_S3_PROTOCOl, GLOBAL_S3_FORCE_PATH_STYLE and AWS_ACCESS_KEY_ID/SECRET when minio is enabled. environment.storage renders last — listing any of those there duplicates env keys and the apiserver rejects the deployment. Mirror only the seven values.yaml defaults.
- storage-api S3 protocol: client sigv4 REGION must equal the chart REGION env (now us-east-1, was stub). S3 protocol keys (secret.s3) bypass storage RLS; they authenticate on https://<domain>/storage/v1/s3, NOT on MinIO directly — in-cluster MinIO needs secret.minio user/password.
- buffet-bronze bucket file_size_limit is 100Mi but the public ingress proxy-body-size is 50m: bigger objects need the in-cluster endpoint or an ingress raise.
- In the code: tf-modules-services/supabase/main.tf (environment.storage, deployment.minio, image digests, output supabase_s3), tf-root-apps (supabase_minio_persistence_size, supabase_s3 output), wrapper apps/contabo/env.hcl (buffet-bronze bucket, 20Gi PVC). Tests: supabase.tftest.hcl run storage_rides_minio_s3_backend.
- Legacy key values live in a Secret consumed as STARTUP env; the chart checksum only covers kong.yml (env-placeholder based), so a Secret value change does NOT roll kong/storage/studio/functions. After rotating legacy keys, kubectl rollout restart those four deployments or they keep the old values.
- storage-api rejects a bucket file_size_limit above the global FILE_SIZE_LIMIT env (413 at create). buffet-bronze uses 52428800 (50Mi) = global cap = ingress proxy-body-size. Bigger objects need both raised (plan P4).
- bucket create raced the storage rollout once (502 one second after helm completed) — transient; re-apply creates it.
- In the code: tf-modules-services/supabase/main.tf (fsGroup, STORAGE_PUBLIC_URL, legacy keys from auth-keys), auth-keys.js (hs256jwt), supabase.tftest.hcl. Verified: aws s3 ls/put/get/rm on s3://buffet-bronze via https://supabase.<domain>/storage/v1/s3, region us-east-1.
