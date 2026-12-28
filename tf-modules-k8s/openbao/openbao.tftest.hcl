# Plan-level proof without a cluster: the chart renders its config into a
# ConfigMap, so the unseal key and the admin password must reach the pod as
# secret-backed environment variables only, and the server must stay a
# ClusterIP upstream of the NetBird reverse proxy (no injector, no CSI, no
# token-review binding).

mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "random" {}

variables {
  mesh_host = "openbao.mesh.kube.test"
}

# generated at apply time; pin them so the rendered values are known at plan
override_resource {
  target          = random_bytes.unseal_key
  override_during = plan
  values = {
    base64 = "dGVzdC11bnNlYWwta2V5LTAxMjM0NTY3ODlhYmNkZWY="
  }
}

override_resource {
  target          = random_password.admin
  override_during = plan
  values = {
    result = "test-admin-password"
  }
}

run "secrets_never_reach_the_chart_values" {
  command = plan

  assert {
    condition = (
      !strcontains(helm_release.openbao.values[0], random_password.admin.result) &&
      !strcontains(helm_release.openbao.values[0], random_bytes.unseal_key.base64)
    )
    error_message = "the unseal key and the admin password must stay in the Secret, never in the chart values (ConfigMap)."
  }

  assert {
    condition = (
      strcontains(local.server_config, "env://OPENBAO_UNSEAL_KEY") &&
      strcontains(local.server_config, "OPENBAO_ADMIN_PASSWORD")
    )
    error_message = "the seal key and the self-init password must be read from the environment."
  }

  assert {
    condition     = kubernetes_secret_v1.bootstrap.data.OPENBAO_UNSEAL_KEY == random_bytes.unseal_key.base64
    error_message = "the bootstrap Secret carries the generated 32-byte seal key, base64 encoded."
  }
}

run "server_shape" {
  command = plan

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).server.dataStorage.size == "1Gi"
    error_message = "the data PVC is 1Gi: the store holds KV entries, not application data."
  }

  assert {
    condition = (
      yamldecode(helm_release.openbao.values[0]).server.resources.requests.cpu == "50m" &&
      yamldecode(helm_release.openbao.values[0]).server.resources.requests.memory == "128Mi" &&
      yamldecode(helm_release.openbao.values[0]).server.resources.limits.memory == "256Mi"
    )
    error_message = "single node budget: 50m / 128Mi requested, 256Mi limit."
  }

  assert {
    condition = (
      yamldecode(helm_release.openbao.values[0]).injector.enabled == false &&
      yamldecode(helm_release.openbao.values[0]).csi.enabled == false &&
      yamldecode(helm_release.openbao.values[0]).server.authDelegator.enabled == false
    )
    error_message = "no injector, no CSI provider, no token-review ClusterRoleBinding: nothing here uses Kubernetes auth."
  }

  assert {
    condition     = strcontains(local.server_config, "https://openbao.mesh.kube.test")
    error_message = "api_addr must be the mesh URL the browser and the Dex callback use."
  }

  # Regression: OpenBao 2.7.0 dropped the file backend and 2.0.0 dropped
  # disable_mlock. Either one makes the pod exit at startup (CrashLoopBackOff).
  assert {
    condition = (
      strcontains(local.server_config, "storage \"pebbledb\"") &&
      !strcontains(local.server_config, "storage \"file\"") &&
      !strcontains(local.server_config, "disable_mlock")
    )
    error_message = "storage must be pebbledb (file was removed in 2.7.0) and disable_mlock must not appear (removed in 2.0.0)."
  }

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).server.updateStrategyType == "RollingUpdate"
    error_message = "the chart default OnDelete would leave a config change unapplied until someone deletes the pod."
  }

  assert {
    condition     = yamldecode(helm_release.openbao.values[0]).server.ha.apiAddr == "https://openbao.mesh.kube.test"
    error_message = "BAO_API_ADDR (chart: server.ha.apiAddr, read in every mode) must be the mesh URL: env beats the config file, and the pod-IP default is unreachable from a browser."
  }

  assert {
    condition     = output.service_port == 8200 && output.connection.address == "https://openbao.mesh.kube.test"
    error_message = "the proxy dials the ClusterIP Service on 8200; the apps layer logs in on the mesh URL."
  }
}
