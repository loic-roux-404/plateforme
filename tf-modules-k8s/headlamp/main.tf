# Headlamp: lightweight cluster UI (workload/node CPU+memory from the
# metrics-server, pod logs, events). One small pod, no database, no agents.
# Admin path is the NetBird reverse proxy (catalog entry in tf-root-paas);
# no ingress here. Login: paste the login token (module output) — bound to
# the built-in `cluster-admin` ClusterRole (operator choice 2026-12-26:
# full read/write from the UI; the NetBird ops gate is the access control).

resource "helm_release" "headlamp" {
  name             = "headlamp"
  repository       = "https://kubernetes-sigs.github.io/headlamp/"
  chart            = "headlamp"
  version          = var.chart_version
  namespace        = "headlamp"
  create_namespace = true
  atomic           = true
  take_ownership   = true
  timeout          = 300

  values = [
    yamlencode({
      replicaCount = 1
      resources = {
        requests = { cpu = "50m", memory = "64Mi" }
        limits   = { cpu = "300m", memory = "128Mi" }
      }
      # binding is terraform-managed below, not the chart's optional one.
      clusterRoleBinding = { create = false }
    })
  ]
}

# cluster-admin: `view` excluded cluster-scoped storage, RBAC and CRDs
# (jobsets, gateway API), so the UI showed forbidden errors on those pages.
resource "kubernetes_cluster_role_binding_v1" "admin" {
  metadata {
    name = "headlamp-cluster-admin"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "cluster-admin"
  }
  subject {
    kind      = "ServiceAccount"
    name      = "headlamp"
    namespace = "headlamp"
  }
  depends_on = [helm_release.headlamp]
}

# Long-lived cluster-admin login token for the chart's ServiceAccount.
resource "kubernetes_secret_v1" "viewer_token" {
  metadata {
    name      = "headlamp-viewer-token"
    namespace = "headlamp"
    annotations = {
      "kubernetes.io/service-account.name" = "headlamp"
    }
  }
  type       = "kubernetes.io/service-account-token"
  depends_on = [helm_release.headlamp]
}
