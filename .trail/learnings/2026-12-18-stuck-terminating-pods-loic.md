---
title: "Stuck-Terminating pods poison cluster operations on the single node"
author: Loic-roux-404
date: 2026-12-18
branch: main
id: l-41a82219
scope: repo
status: active
src: agent
touches:
  - tf-modules-k8s/longhorn/main.tf
---

## Decided

- On the single node, a pod stuck `Terminating` (or a ghost `Running` pod) is fixed by force-deleting the pod so its controller recreates it — never by retrying the operation that hangs on it.

## Watch out

**Ghost public controller pod**: a pod whose container is gone from containerd while kubelet still reports `Running` (empty `CNI-HOSTPORT-DNAT` chain) refuses node :443 — force-delete the pod so the daemonset recreates it. Cause unknown; watch for recurrence. (Historical, internal ingress deleted 2026-12-13: a second ingress-nginx needs its own `controller.ingressClassResource.controllerValue` — controllers match IngressClasses by `spec.controller`, not by class name, and `spec.controller` is immutable.)

**Stuck-Terminating longhorn-manager poisons every PVC operation**: the manager pod serves the `longhorn-admission-webhook` Service; when it hangs `Terminating` (same node-level pattern as the CoreDNS lameduck deadlock) the webhook has no endpoints, PVC deletes/patches hang on `pvc-protection`, and every helm install that needs a PVC times out with pods `Pending: persistentvolumeclaim … is being deleted`. Fix, in order:

1. Force-delete the manager pod (daemonset recreates, endpoints return).
2. Patch the stale PVC finalizers to null.
3. `helm uninstall` any `pending-install` release left by a killed apply.
4. Re-apply.

Never retry the install before clearing the PVCs — the retry budget burns on the same symptom.

In the code: `tf-modules-k8s/longhorn` (admission webhook), ingress-nginx daemonset (paas layer).