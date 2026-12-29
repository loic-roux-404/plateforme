# Plan-level proof of the observability wiring without a cluster: one stack
# release (metrics + logs + agents + alerting), a second vmalert for LogsQL,
# the label-based scrape convention and the platform scrapes, and an
# Alertmanager that only posts to Discord once a webhook URL is configured.
mock_provider "helm" {}
mock_provider "kubernetes" {}

run "stack_defaults" {
  command = plan

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).vlsingle.enabled == true &&
      yamldecode(helm_release.victoria.values[0]).vlsingle.spec.serviceSpec.spec.clusterIP == "10.43.0.250" &&
    yamldecode(helm_release.victoria.values[0]).vlsingle.spec.serviceSpec.useAsDefault == true)
    error_message = "VictoriaLogs runs in the stack, and the fixed ClusterIP the journald uploader dials lands on the main Service (useAsDefault), not an additional one."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).vmsingle.spec.retentionPeriod == "14d" &&
      yamldecode(helm_release.victoria.values[0]).vlsingle.spec.retentionPeriod == "14d" &&
      yamldecode(helm_release.victoria.values[0]).vmsingle.spec.storage.storageClassName == "longhorn" &&
    yamldecode(helm_release.victoria.values[0]).vlsingle.spec.storage.resources.requests.storage == "10Gi")
    error_message = "Both databases keep 14 days on a 10Gi Longhorn volume."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).grafana.enabled == false &&
      yamldecode(helm_release.victoria.values[0]).defaultRules.enabled == true &&
    yamldecode(helm_release.victoria.values[0]).fullnameOverride == "vm")
    error_message = "No Grafana; the chart's default rules stay on; object names stay <kind>-vm."
  }

  assert {
    condition = (helm_release.perses.chart == "perses" &&
      yamldecode(helm_release.perses.values[0]).persistence.enabled == true &&
      yamldecode(helm_release.perses.values[0]).volumeMounts[0].mountPath == "/etc/perses/provisioning" &&
    length(kubernetes_config_map_v1.perses_provisioning.data) == 7)
    error_message = "Perses is the metrics + logs UI: persistent file DB, project + two datasources + four dashboards provisioned from the mounted ConfigMap."
  }

  assert {
    condition = (jsondecode(kubernetes_config_map_v1.perses_provisioning.data["logs-datasource.json"]).spec.default == false &&
      jsondecode(kubernetes_config_map_v1.perses_provisioning.data["logs-datasource.json"]).spec.plugin.kind == "VictoriaLogsDatasource" &&
    strcontains(kubernetes_config_map_v1.perses_provisioning.data["logs-datasource.json"], "http://vlsingle-vm.monitoring.svc:9428"))
    error_message = "VictoriaLogs is a second, non-default datasource: logs queries select it explicitly, metrics queries keep the default."
  }

  assert {
    condition = ([for v in jsondecode(kubernetes_config_map_v1.perses_provisioning.data["logs.json"]).spec.variables : v.spec.name] == ["namespace", "pod", "search"] &&
      jsondecode(kubernetes_config_map_v1.perses_provisioning.data["logs.json"]).spec.variables[0].spec.plugin.spec.fieldName == "kubernetes.pod_namespace" &&
    jsondecode(kubernetes_config_map_v1.perses_provisioning.data["logs.json"]).spec.panels.logs_table.spec.plugin.kind == "LogsTable")
    error_message = "Logs dashboard: namespace/pod selects from vlagent stream fields, a LogsQL search box, and a LogsTable panel."
  }

  assert {
    condition = (jsondecode(kubernetes_config_map_v1.perses_provisioning.data["datasource.json"]).spec.default == true &&
    strcontains(kubernetes_config_map_v1.perses_provisioning.data["datasource.json"], "http://vmsingle-vm.monitoring.svc:8428"))
    error_message = "The default datasource proxies VictoriaMetrics through the Perses server."
  }

  assert {
    condition = ([for v in jsondecode(kubernetes_config_map_v1.perses_provisioning.data["workloads.json"]).spec.variables : v.spec.name] == ["namespace", "pod"] &&
      jsondecode(kubernetes_config_map_v1.perses_provisioning.data["workloads.json"]).spec.variables[1].spec.plugin.spec.matchers[0] == "container_memory_working_set_bytes{container!=\"\",container!=\"POD\",namespace=~\"$namespace\"}" &&
    strcontains(kubernetes_config_map_v1.perses_provisioning.data["workloads.json"], "pod=~\\\"$pod\\\""))
    error_message = "Workloads has namespace and pod selects; the pod list follows the namespace selection and the pod panels filter on both."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).vlagent.spec.k8sCollector.enabled == true &&
      strcontains(yamldecode(helm_release.victoria.values[0]).vlagent.spec.extraArgs["fileCollector.glob"], "/var/lib/rancher/rke2/agent/logs/kubelet.log") &&
    strcontains(yamldecode(helm_release.victoria.values[0]).vlagent.spec.extraArgs["fileCollector.glob"], "/var/lib/rancher/rke2/agent/containerd/containerd.log"))
    error_message = "vlagent collects pod logs and the RKE2 kubelet/containerd files."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).alertmanager.config.route.receiver == "blackhole" &&
    length(yamldecode(helm_release.victoria.values[0]).alertmanager.config.route.routes) == 0)
    error_message = "Without a Discord webhook URL nothing is delivered, at any severity."
  }

  assert {
    condition     = yamldecode(helm_release.victoria.values[0]).alertmanager.spec.image.tag == "v0.35.1"
    error_message = "Alertmanager is pinned >= 0.27: discord_configs needs the Discord receiver."
  }

  assert {
    condition = ([
      for g in yamldecode(helm_release.victoria.values[0]).extraRules.longhorn.groups : g.rules[0].labels.severity
      ][0] == "critical" && [
      for g in yamldecode(helm_release.victoria.values[0]).extraRules.platform.groups : g.rules[0].labels.severity
      ][0] == "critical" && [
      for g in yamldecode(helm_release.victoria.values[0]).extraRules.platform.groups : g.rules[1].labels.severity
    ][0] == "warning")
    error_message = "Platform severities: unhealthy Longhorn volume and broken cert renewal page (critical); kernel OOM stays warning (UI only)."
  }
}

run "discord_webhook_routes_alerts" {
  command = plan

  variables {
    alert_discord_webhook_url = "https://discord.com/api/webhooks/123/test-token"
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).alertmanager.config.route.receiver == "blackhole" &&
      yamldecode(helm_release.victoria.values[0]).alertmanager.config.route.routes[0].receiver == "discord" &&
      yamldecode(helm_release.victoria.values[0]).alertmanager.config.route.routes[0].matchers[0] == "severity=\"critical\"" &&
      yamldecode(helm_release.victoria.values[0]).alertmanager.config.receivers[1].discord_configs[0].webhook_url == "https://discord.com/api/webhooks/123/test-token" &&
    yamldecode(helm_release.victoria.values[0]).alertmanager.config.receivers[1].discord_configs[0].send_resolved == true)
    error_message = "Only critical alerts route to Discord (resolved included); warning/info and Watchdog fall through to blackhole."
  }
}

run "scrapes" {
  command = plan

  assert {
    condition = (length([
      for o in yamldecode(helm_release.victoria.values[0]).extraObjects : o
      if o.kind == "VMServiceScrape"
    ]) == 4)
    error_message = "One convention scrape plus longhorn, cert-manager and dex; no n8n scrape while n8n is off (empty pool alert)."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).extraObjects[0].spec.selector.matchLabels.monitoring == "true" &&
      yamldecode(helm_release.victoria.values[0]).extraObjects[0].spec.namespaceSelector.any == true &&
    yamldecode(helm_release.victoria.values[0]).extraObjects[0].spec.endpoints[0].port == "metrics")
    error_message = "Apps are scraped by Service label monitoring=true and a port named metrics, in any namespace."
  }

  assert {
    condition = ([
      for o in yamldecode(helm_release.victoria.values[0]).extraObjects : o.spec.endpoints[0]
      if o.metadata.name == "longhorn"
      ][0].port == "manager" && [
      for o in yamldecode(helm_release.victoria.values[0]).extraObjects : o.spec.endpoints[0]
      if o.metadata.name == "dex"
    ][0].port == "telemetry")
    error_message = "Longhorn uses the manager port, Dex the telemetry port."
  }
}

run "platform_rules" {
  command = plan

  assert {
    condition = (length(flatten([
      for g in yamldecode(helm_release.victoria.values[0]).extraRules.longhorn.groups : g.rules
      ])) == 1 && length(flatten([
      for g in yamldecode(helm_release.victoria.values[0]).extraRules.platform.groups : g.rules
    ])) == 2)
    error_message = "Extra rules: unhealthy Longhorn volume, expiring certificate, kernel OOM kill."
  }
}

run "logs_vmalert" {
  command = plan

  assert {
    condition = (yamldecode(helm_release.logs_alert.values[0]).server.datasource.url == "http://vlsingle-vm.monitoring.svc:9428" &&
      yamldecode(helm_release.logs_alert.values[0]).server.remoteWrite.url == "http://vmsingle-vm.monitoring.svc:8428" &&
    yamldecode(helm_release.logs_alert.values[0]).server.notifier.url == "http://vmalertmanager-vm.monitoring.svc:9093")
    error_message = "The second vmalert queries VictoriaLogs, persists state in VictoriaMetrics and notifies the stack's Alertmanager."
  }

  assert {
    condition = (yamldecode(helm_release.logs_alert.values[0]).server.config.alerts.groups[0].type == "vlogs" &&
    yamldecode(helm_release.logs_alert.values[0]).alertmanager.enabled == false)
    error_message = "LogsQL group type, and no second Alertmanager."
  }
}

# Alert Source links: the default is vmalert's own pod hostname, unreachable
# outside the cluster. With the mesh UI URL set, both vmalerts must deep-link
# the Perses explore page (project paas) with the alert expr as a template.
run "alert_source_links" {
  command = plan

  variables {
    alert_source_base_url = "https://metrics.mesh.example.com"
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs["external.url"] == "https://metrics.mesh.example.com" &&
      strcontains(yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs["external.alert.source"], "explore?project=paas&explorer=Prometheus-PrometheusExplorer&data=") &&
      strcontains(yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs["external.alert.source"], "PrometheusTimeSeriesQuery") &&
    strcontains(yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs["external.alert.source"], "(.Expr | jsonEscape) | queryEscape") &&
    strcontains(yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs["external.alert.source"], "{{ \"{{\" }}"))
    error_message = "Metrics alerts link to the Perses Prometheus explorer, expr JSON-quoted/URL-escaped, with the vmalert {{ }} escaped for the stack chart's tpl."
  }

  assert {
    condition = (yamldecode(helm_release.logs_alert.values[0]).server.extraArgs["external.url"] == "https://metrics.mesh.example.com" &&
      strcontains(yamldecode(helm_release.logs_alert.values[0]).server.extraArgs["external.alert.source"], "explore?project=paas&explorer=LogExplorer-LogExplorer&data=") &&
      strcontains(yamldecode(helm_release.logs_alert.values[0]).server.extraArgs["external.alert.source"], "VictoriaLogsLogQuery") &&
    strcontains(yamldecode(helm_release.logs_alert.values[0]).server.extraArgs["external.alert.source"], "{{ printf"))
    error_message = "LogsQL alerts link to the Perses log explorer; the alert chart passes flags raw, so the vmalert {{ }} stays unescaped."
  }
}

run "alert_source_default_keeps_pod_link" {
  command = plan

  assert {
    condition = (length(yamldecode(helm_release.victoria.values[0]).vmalert.spec.extraArgs) == 0 &&
    length(yamldecode(helm_release.logs_alert.values[0]).server.extraArgs) == 0)
    error_message = "Without a reachable UI URL no external.url is set: vmalert keeps its default Source link."
  }
}

# Found on the first prod apply (2026-12-28): vlagent OOMKilled at 128Mi while
# reading the initial backlog, three control-plane scrapes that RKE2 can never
# serve, and the Longhorn scrape dropped by Longhorn's own NetworkPolicy.
run "first_apply_fixes" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.victoria.values[0]).vlagent.spec.resources.limits.memory == "512Mi"
    error_message = "vlagent needs headroom for the first read of every log file: 128Mi OOMKilled it in under a second."
  }

  assert {
    condition     = yamldecode(helm_release.victoria.values[0]).vlsingle.spec.resources.limits.memory == "1Gi"
    error_message = "VictoriaLogs OOMKilled five times at 512Mi while the backlog was replayed, and sits near 390Mi afterwards."
  }

  assert {
    condition = (yamldecode(helm_release.victoria.values[0]).kubeControllerManager.enabled == false &&
      yamldecode(helm_release.victoria.values[0]).kubeScheduler.enabled == false &&
    yamldecode(helm_release.victoria.values[0]).kubeEtcd.enabled == false)
    error_message = "RKE2 embeds scheduler/controller-manager (loopback only) and etcd (own CA): their default scrapes stay off."
  }

  assert {
    condition = (kubernetes_network_policy_v1.longhorn_scrape.metadata[0].namespace == "longhorn-system" &&
      kubernetes_network_policy_v1.longhorn_scrape.spec[0].ingress[0].ports[0].port == "9500" &&
      kubernetes_network_policy_v1.longhorn_scrape.spec[0].ingress[0].from[0].pod_selector[0].match_labels["app.kubernetes.io/name"] == "vmagent" &&
    kubernetes_network_policy_v1.longhorn_scrape.spec[0].ingress[0].from[0].namespace_selector[0].match_labels["kubernetes.io/metadata.name"] == "monitoring")
    error_message = "Longhorn's manager NetworkPolicy admits only Longhorn pods: vmagent needs an explicit allowance on the manager port."
  }
}
