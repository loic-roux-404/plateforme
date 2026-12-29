# VictoriaMetrics-only observability. Metrics land in VictoriaMetrics, logs in
# VictoriaLogs (VictoriaMetrics itself stores no logs). One operator-managed
# stack release runs vmsingle + vmagent + vmalert + Alertmanager + vlsingle +
# vlagent + node-exporter + kube-state-metrics; a second vmalert evaluates
# LogsQL rules, because one vmalert instance queries one datasource.
# No Prometheus server, no Grafana, no Loki: Perses is the single UI for
# metrics and logs (dashboards, namespace/pod variable selects, LogsQL search),
# fronted by the NetBird reverse proxy. The databases' built-in UIs stay
# in-cluster only.

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = var.namespace
  }
}

# Perses provisioning: project, datasource and dashboards are injected from
# this directory at startup and re-injected every 10m (provisioning.interval),
# so UI edits to the managed dashboards are reverted. The datasource URL is
# rendered here because it follows var.namespace.
resource "kubernetes_config_map_v1" "perses_provisioning" {
  metadata {
    name      = local.perses_provisioning_configmap
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }

  data = {
    "project.json" = file("${path.module}/provisioning/project.json")
    "datasource.json" = jsonencode({
      kind     = "Datasource"
      metadata = { name = "victoriametrics", project = "paas" }
      spec = {
        default = true
        plugin = {
          kind = "PrometheusDatasource"
          spec = { proxy = { kind = "HTTPProxy", spec = { url = local.metrics_url } } }
        }
      }
    })
    "logs-datasource.json" = jsonencode({
      kind     = "Datasource"
      metadata = { name = "victorialogs", project = "paas" }
      spec = {
        # victoriametrics stays the default; every logs query/variable
        # selects this datasource explicitly.
        default = false
        plugin = {
          kind = "VictoriaLogsDatasource"
          spec = { proxy = { kind = "HTTPProxy", spec = { url = local.logs_url } } }
        }
      }
    })
    "node.json"      = file("${path.module}/provisioning/node.json")
    "workloads.json" = file("${path.module}/provisioning/workloads.json")
    "platform.json"  = file("${path.module}/provisioning/platform.json")
    # logs.json variables use field+query: the image bundles VictoriaLogs
    # plugin 0.5.2; fieldName only exists in the unreleased 0.6.0-beta schema.
    "logs.json" = file("${path.module}/provisioning/logs.json")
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
  perses_provisioning_configmap = "perses-provisioning"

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
          # Single node: a degraded/faulted volume puts data at risk — page.
          labels = {
            severity = "critical"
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
            alert = "CertificateExpiringSoon"
            expr  = "certmanager_certificate_expiration_timestamp_seconds - time() < 14 * 24 * 3600"
            "for" = "1h"
            # cert-manager auto-renews; firing for 1h means renewal is broken
            # and public TLS dies in under 14 days — page, don't bury.
            labels = { severity = "critical" }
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

  # Alert Source links: vmalert's default points at its own pod hostname, which
  # only resolves in-cluster. With alert_source_base_url set, both vmalerts
  # deep-link the Perses explore page (project paas, expr preloaded) instead.
  # jsonEscape quotes the expr as a JSON string, queryEscape URL-encodes the
  # whole data blob; explorer keys are <plugin module>-<Explore plugin name>.
  #
  # The k8s-stack chart runs `tpl (toYaml $spec)` over the VMAlert spec, so the
  # vmalert template's outer {{ }} must be escaped as {{ "{{" }} / {{ "}}" }}
  # to survive Helm as literal text (the chart's own Grafana source does this).
  # The JSON's inner }} stay raw — they are plain text to tpl. perses_logs_source
  # below is NOT escaped: the victoria-metrics-alert chart passes extraArgs as
  # CLI flags without tpl.
  perses_metric_source = chomp(<<-TPL
    explore?project=paas&explorer=Prometheus-PrometheusExplorer&data={{ "{{" }} printf `{"tab":"graph","queries":[{"kind":"TimeSeriesQuery","spec":{"plugin":{"kind":"PrometheusTimeSeriesQuery","spec":{"query":%s,"datasource":{"kind":"PrometheusDatasource","name":"victoriametrics"}}}}}}]}` (.Expr | jsonEscape) | queryEscape {{ "}}" }}
  TPL
  )
  perses_logs_source = chomp(<<-TPL
    explore?project=paas&explorer=LogExplorer-LogExplorer&data={{ printf `{"queries":[{"kind":"LogQuery","spec":{"plugin":{"kind":"VictoriaLogsLogQuery","spec":{"query":%s,"datasource":{"kind":"VictoriaLogsDatasource","name":"victorialogs"}}}}}]}` (.Expr | jsonEscape) | queryEscape }}
  TPL
  )

  # Discord needs nothing from the apps layer: the webhook URL comes from the
  # paas layer. Without it, alerts go to blackhole. The discord receiver is
  # appended with a for-expression, not a ternary: the two receiver shapes do
  # not unify into one tuple type.
  # Severity policy: only critical pages Discord. warning/info (and the
  # label-less Watchdog/InfoInhibitor) fall through to blackhole and stay
  # visible in the Alertmanager/Perses UI only — chart default rules label
  # transient churn (pod restarts, rollout mismatches, scrape gaps) warning,
  # and those used to spam the channel on every apply.
  alertmanager_config = {
    route = {
      receiver        = "blackhole"
      group_by        = ["alertname"]
      group_wait      = "30s"
      group_interval  = "5m"
      repeat_interval = "12h"
      routes = [for u in [var.alert_discord_webhook_url] : {
        receiver = "discord"
        matchers = ["severity=\"critical\""]
      } if u != null]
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
    defaultDashboards = { enabled = false } # Grafana-sidecar dashboards; Perses uses its own ConfigMap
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
      }
    }

    vmagent = {
      spec = {
        # 2m, not 30s: single-node CPU budget (operator choice 2026-12-28);
        # halves vmagent/vmsingle ingest and the apiserver/kubelet scrape load
        scrapeInterval = "2m"
        resources = {
          requests = { cpu = "50m", memory = "128Mi" }
          limits   = { memory = "256Mi" }
        }
      }
    }

    vmalert = {
      spec = {
        evaluationInterval = "30s"
        extraArgs = var.alert_source_base_url == null ? {} : {
          "external.url"          = var.alert_source_base_url
          "external.alert.source" = local.perses_metric_source
        }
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
      extraArgs = var.alert_source_base_url == null ? {} : {
        "external.url"          = var.alert_source_base_url
        "external.alert.source" = local.perses_logs_source
      }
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

# Perses: the metrics UI (replaces vmui). Chart defaults already disable auth
# (NetBird ops is the gate), keep the file DB at /perses and provision from
# /etc/perses/provisioning. Persistence keeps UI-created dashboards across
# restarts; the provisioned ones are re-injected from the ConfigMap anyway.
resource "helm_release" "perses" {
  name             = "perses"
  repository       = "https://perses.github.io/helm-charts/"
  chart            = "perses"
  version          = var.perses_chart_version
  namespace        = kubernetes_namespace_v1.monitoring.metadata[0].name
  timeout          = 600
  wait_for_jobs    = true
  atomic           = true
  take_ownership   = true
  create_namespace = false

  depends_on = [helm_release.victoria]

  values = [yamlencode({
    fullnameOverride = "perses"
    testFramework    = { enabled = false }
    persistence = {
      enabled      = true
      storageClass = var.storage_class
      size         = "1Gi"
    }
    resources = {
      requests = { cpu = "50m", memory = "64Mi" }
      limits   = { memory = "256Mi" }
    }
    volumes = [{
      name      = "provisioning"
      configMap = { name = local.perses_provisioning_configmap }
    }]
    volumeMounts = [{
      name      = "provisioning"
      mountPath = "/etc/perses/provisioning"
      readOnly  = true
    }]
  })]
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
