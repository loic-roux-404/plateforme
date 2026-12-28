# VictoriaMetrics-only observability. Metrics land in VictoriaMetrics, logs in
# VictoriaLogs (VictoriaMetrics itself stores no logs). One operator-managed
# stack release runs vmsingle + vmagent + vmalert + Alertmanager + vlsingle +
# vlagent + node-exporter + kube-state-metrics; a second vmalert evaluates
# LogsQL rules, because one vmalert instance queries one datasource.
# No Prometheus server, no Grafana, no Loki: the UIs are vmui (/vmui) and
# VictoriaLogs (/select/vmui), both fronted by the NetBird reverse proxy.

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = var.namespace
  }
}

# vmui reads predefined dashboards from a directory (-vmui.customDashboardsPath).
resource "kubernetes_config_map_v1" "dashboards" {
  metadata {
    name      = local.dashboards_configmap
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }

  data = {
    "node.json"      = file("${path.module}/dashboards/node.json")
    "workloads.json" = file("${path.module}/dashboards/workloads.json")
    "platform.json"  = file("${path.module}/dashboards/platform.json")
  }
}

# Longhorn's own longhorn-manager NetworkPolicy admits only Longhorn pods, so
# the manager scrape times out (Calico drops it) without this allowance.
# Policies are additive: this opens one port to vmagent, nothing else.
resource "kubernetes_network_policy_v1" "longhorn_scrape" {
  metadata {
    name      = "allow-vmagent-metrics"
    namespace = "longhorn-system"
  }

  spec {
    pod_selector {
      match_labels = { app = "longhorn-manager" }
    }

    policy_types = ["Ingress"]

    ingress {
      from {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = var.namespace }
        }
        pod_selector {
          match_labels = { "app.kubernetes.io/name" = "vmagent" }
        }
      }

      ports {
        port     = "9500"
        protocol = "TCP"
      }
    }
  }
}

locals {
  dashboards_configmap = "vm-dashboards"

  # Operator-generated Service names: <kind>-<release>.
  metrics_service      = "vmsingle-vm"
  logs_service         = "vlsingle-vm"
  alertmanager_service = "vmalertmanager-vm"

  metrics_url = "http://${local.metrics_service}.${var.namespace}.svc:8428"
  logs_url    = "http://${local.logs_service}.${var.namespace}.svc:9428"

  # Scrape convention for every app: Service label monitoring=true + a port
  # named `metrics` (litellm, rke2-ingress-nginx-controller-metrics, ...).
  # The platform services below have no such label, so they get explicit
  # scrapes. vmagent selects all VMServiceScrapes (selectAllByDefault).
  service_scrapes = [
    {
      apiVersion = "operator.victoriametrics.com/v1beta1"
      kind       = "VMServiceScrape"
      metadata   = { name = "monitoring-labelled", namespace = var.namespace }
      spec = {
        selector          = { matchLabels = { monitoring = "true" } }
        namespaceSelector = { any = true }
        endpoints         = [{ port = "metrics" }]
      }
    },
    {
      apiVersion = "operator.victoriametrics.com/v1beta1"
      kind       = "VMServiceScrape"
      metadata   = { name = "longhorn", namespace = var.namespace }
      spec = {
        selector          = { matchLabels = { app = "longhorn-manager" } }
        namespaceSelector = { matchNames = ["longhorn-system"] }
        endpoints         = [{ port = "manager" }]
      }
    },
    {
      apiVersion = "operator.victoriametrics.com/v1beta1"
      kind       = "VMServiceScrape"
      metadata   = { name = "cert-manager", namespace = var.namespace }
      spec = {
        selector = { matchLabels = {
          "app.kubernetes.io/name"      = "cert-manager"
          "app.kubernetes.io/component" = "controller"
        } }
        namespaceSelector = { matchNames = ["cert-manager"] }
        endpoints         = [{ port = "tcp-prometheus-servicemonitor" }]
      }
    },
    {
      apiVersion = "operator.victoriametrics.com/v1beta1"
      kind       = "VMServiceScrape"
      metadata   = { name = "dex", namespace = var.namespace }
      spec = {
        selector          = { matchLabels = { "app.kubernetes.io/name" = "dex" } }
        namespaceSelector = { matchNames = [var.dex_namespace] }
        endpoints         = [{ port = "telemetry" }]
      }
    },
  ]
  # n8n is optional and off in every env; an unconditional scrape for it left
  # an empty pool and a permanent ScrapePoolHasNoTargets alert. Re-add a scrape
  # (targetPort 5678) when n8n is actually enabled.

  # On top of the chart's default Kubernetes/node rules.
  extra_rules = {
    longhorn = {
      groups = [{
        name = "longhorn"
        rules = [{
          alert = "LonghornVolumeNotHealthy"
          expr  = "longhorn_volume_robustness{state=~\"degraded|faulted\"} == 1"
          "for" = "5m"
          labels = {
            severity = "warning"
          }
          annotations = {
            summary = "Longhorn volume {{ $labels.volume }} is {{ $labels.state }}"
          }
        }]
      }]
    }
    platform = {
      groups = [{
        name = "platform"
        rules = [
          {
            alert  = "CertificateExpiringSoon"
            expr   = "certmanager_certificate_expiration_timestamp_seconds - time() < 14 * 24 * 3600"
            "for"  = "1h"
            labels = { severity = "warning" }
            annotations = {
              summary = "Certificate {{ $labels.namespace }}/{{ $labels.name }} expires in under 14 days"
            }
          },
          {
            alert  = "KernelOOMKill"
            expr   = "increase(node_vmstat_oom_kill[10m]) > 0"
            labels = { severity = "warning" }
            annotations = {
              summary = "Kernel OOM kill on {{ $labels.instance }}"
            }
          },
        ]
      }]
    }
  }

  # Discord needs nothing from the apps layer: the webhook URL comes from the
  # paas layer. Without it, alerts go to blackhole. The discord receiver is
  # appended with a for-expression, not a ternary: the two receiver shapes do
  # not unify into one tuple type.
  alertmanager_config = {
    route = {
      receiver        = var.alert_discord_webhook_url == null ? "blackhole" : "discord"
      group_by        = ["alertname"]
      group_wait      = "30s"
      group_interval  = "5m"
      repeat_interval = "12h"
      # Watchdog is the always-firing dead-man's switch, not an incident:
      # mute it so Discord only carries actionable alerts.
      routes = [{
        receiver = "blackhole"
        matchers = ["alertname=\"Watchdog\""]
      }]
    }
    receivers = concat(
      [{ name = "blackhole" }],
      [for u in [var.alert_discord_webhook_url] : {
        name = "discord"
        discord_configs = [{
          webhook_url   = u
          send_resolved = true
        }]
      } if u != null]
    )
  }

  stack_values = {
    # Keeps the operator's object names at <kind>-vm (vmsingle-vm, vlsingle-vm).
    fullnameOverride  = "vm"
    grafana           = { enabled = false }
    defaultDashboards = { enabled = false } # Grafana-sidecar dashboards; vmui uses the ConfigMap
    defaultRules      = { enabled = true }

    # RKE2 embeds these in rke2-server: scheduler and controller-manager listen
    # on loopback only, etcd metrics need its own CA. The chart's default
    # scrapes for them can never come up here.
    kubeControllerManager = { enabled = false }
    kubeScheduler         = { enabled = false }
    kubeEtcd              = { enabled = false }

    "victoria-metrics-operator" = {
      resources = {
        requests = { cpu = "50m", memory = "64Mi" }
        limits   = { memory = "192Mi" }
      }
    }

    vmsingle = {
      spec = {
        retentionPeriod = var.retention
        storage = {
          storageClassName = var.storage_class
          resources        = { requests = { storage = var.metrics_storage_size } }
        }
        resources = {
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { memory = "768Mi" }
        }
        extraArgs = {
          "vmui.customDashboardsPath" = "/etc/vm/dashboards"
        }
        volumes = [{
          name      = "dashboards"
          configMap = { name = local.dashboards_configmap }
        }]
        volumeMounts = [{
          name      = "dashboards"
          mountPath = "/etc/vm/dashboards"
        }]
      }
    }

    vmagent = {
      spec = {
        scrapeInterval = "30s"
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { memory = "256Mi" }
        }
      }
    }

    vmalert = {
      spec = {
        evaluationInterval = "30s"
        resources = {
          requests = { cpu = "25m", memory = "64Mi" }
          limits   = { memory = "128Mi" }
        }
      }
    }

    alertmanager = {
      config = local.alertmanager_config
      spec = {
        # discord_configs needs Alertmanager >= 0.27; pin the tag so the
        # operator's default image can never drop below it.
        image = { tag = "v0.35.1" }
        resources = {
          requests = { cpu = "25m", memory = "32Mi" }
          limits   = { memory = "128Mi" } # 43Mi steady on the old 64Mi limit
        }
      }
    }

    vlsingle = {
      enabled = true
      spec = {
        retentionPeriod = var.retention
        storage = {
          storageClassName = var.storage_class
          resources        = { requests = { storage = var.logs_storage_size } }
        }
        # 512Mi OOMKilled it five times while vlagent replayed the log backlog;
        # it sits at ~390Mi afterwards and grows with the index.
        resources = {
          requests = { cpu = "100m", memory = "256Mi" }
          limits   = { memory = "1Gi" }
        }
        # Fixed IP: the host's journald uploader cannot resolve cluster DNS.
        # useAsDefault patches the main Service (ports/selector inherited);
        # without it the operator would create a second, additional Service.
        serviceSpec = {
          useAsDefault = true
          spec         = { clusterIP = var.logs_cluster_ip }
        }
      }
    }

    vlagent = {
      enabled = true
      spec = {
        k8sCollector = { enabled = true }
        # RKE2 keeps kubelet/containerd logs in files, not journald.
        # Repeatable flags take a comma-separated list in operator extraArgs.
        extraArgs = {
          "fileCollector.glob" = "/var/lib/rancher/rke2/agent/logs/kubelet.log,/var/lib/rancher/rke2/agent/containerd/containerd.log"
        }
        volumes = [{
          name     = "rke2-agent"
          hostPath = { path = "/var/lib/rancher/rke2/agent" }
        }]
        volumeMounts = [{
          name      = "rke2-agent"
          mountPath = "/var/lib/rancher/rke2/agent"
          readOnly  = true
        }]
        # First start has no checkpoints: vlagent reads every pod log plus the
        # kubelet/containerd files from the beginning. 128Mi OOMKilled it in
        # under a second on a node with 12 days of logs.
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { memory = "512Mi" }
        }
      }
    }

    "prometheus-node-exporter" = {
      resources = {
        requests = { cpu = "25m", memory = "32Mi" }
        limits   = { memory = "64Mi" }
      }
    }

    "kube-state-metrics" = {
      resources = {
        requests = { cpu = "50m", memory = "64Mi" }
        limits   = { memory = "128Mi" }
      }
    }

    extraObjects = local.service_scrapes
    extraRules   = local.extra_rules
  }

  logs_alert_values = {
    alertmanager = { enabled = false } # the stack release already runs one
    server = {
      datasource  = { url = local.logs_url }
      remoteWrite = { url = local.metrics_url }
      remoteRead  = { url = local.metrics_url }
      notifier    = { url = "http://${local.alertmanager_service}.${var.namespace}.svc:9093" }
      resources = {
        requests = { cpu = "25m", memory = "64Mi" }
        limits   = { memory = "128Mi" }
      }
      config = {
        alerts = {
          groups = [{
            name     = "pod-logs"
            type     = "vlogs"
            interval = "5m"
            rules = [{
              alert  = "PodLogPanic"
              expr   = "\"panic:\" | stats count() as panics | filter panics:>0"
              labels = { severity = "warning" }
              annotations = {
                summary = "panic: logged by a pod in the last 5 minutes"
              }
            }]
          }]
        }
      }
    }
  }
}

resource "helm_release" "victoria" {
  name             = "vm"
  repository       = "https://victoriametrics.github.io/helm-charts/"
  chart            = "victoria-metrics-k8s-stack"
  version          = var.stack_chart_version
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  timeout          = 900
  wait_for_jobs    = true
  atomic           = true
  take_ownership   = true
  create_namespace = false

  values = [yamlencode(local.stack_values)]
}

# Second vmalert: LogsQL rules against VictoriaLogs, alert state and recording
# rules in VictoriaMetrics, notifications through the same Alertmanager.
resource "helm_release" "logs_alert" {
  name             = "vla"
  repository       = "https://victoriametrics.github.io/helm-charts/"
  chart            = "victoria-metrics-alert"
  version          = var.alert_chart_version
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  timeout          = 600
  wait_for_jobs    = true
  atomic           = true
  take_ownership   = true
  create_namespace = false

  depends_on = [helm_release.victoria]

  values = [yamlencode(local.logs_alert_values)]
}
