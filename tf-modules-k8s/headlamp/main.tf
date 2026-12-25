# Headlamp: lightweight cluster UI (workload/node CPU+memory from the
# metrics-server, pod logs, events). One small pod, no database, no agents.
# Admin path is the NetBird reverse proxy (catalog entry in tf-root-paas);
# no ingress here. Login: paste the viewer token (module output) — the
# built-in `view` ClusterRole (includes metrics.k8s.io), never cluster-admin.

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
      # the chart's optional binding defaults to cluster-admin; the login
      # identity is the read-only viewer token below, not the pod SA.
      clusterRoleBinding = { create = false }
    })
  ]
}

# The built-in `view` ClusterRole covers workloads, nodes, pods/log AND
# metrics.k8s.io (pods/nodes) — no custom role needed, and no secret reads.
resource "kubernetes_cluster_role_binding_v1" "view" {
  metadata {
    name = "headlamp-view"
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "view"
  }
  subject {
    kind      = "ServiceAccount"
    name      = "headlamp"
    namespace = "headlamp"
  }
  depends_on = [helm_release.headlamp]
}

# Long-lived read-only login token for the chart's ServiceAccount.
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
