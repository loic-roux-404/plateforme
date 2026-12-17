# Plan-level proof of the LiteLLM wiring without a cluster: the customai
# resource must point at the gateway with a $var key reference, the master
# key must travel through the secret-backed Job, and no AI wiring may exist
# when the gateway is not deployed.

mock_provider "helm" {}
mock_provider "kubernetes" {}
mock_provider "random" {}
mock_provider "restful" {}

run "ai_off_without_gateway" {
  command = plan

  variables {
    mesh_host         = "windmill.mesh.kube.test"
    superadmin_secret = "test-superadmin"
  }

  assert {
    condition     = length(kubernetes_job_v1.customai) == 0
    error_message = "no customai Job without the gateway"
  }

  assert {
    condition     = length(kubernetes_secret_v1.litellm_key) == 0
    error_message = "no master-key secret without the gateway"
  }

  assert {
    condition     = !contains(keys(restful_operation.instance_setting), "ai_config")
    error_message = "ai_config must not be posted without the gateway"
  }
}

run "missing_master_key_rejected" {
  command = plan

  variables {
    mesh_host         = "windmill.mesh.kube.test"
    superadmin_secret = "test-superadmin"
    litellm_base_url  = "http://litellm.litellm.svc.cluster.local:4000/v1"
    litellm_api_key   = ""
  }

  expect_failures = [kubernetes_secret_v1.litellm_key]
}

run "gateway_wiring" {
  command = plan

  variables {
    mesh_host         = "windmill.mesh.kube.test"
    superadmin_secret = "test-superadmin"
    litellm_base_url  = "http://litellm.litellm.svc.cluster.local:4000/v1"
    litellm_api_key   = "test-master-key"
  }

  assert {
    condition     = kubernetes_secret_v1.litellm_key[0].data.LITELLM_API_KEY == "test-master-key"
    error_message = "the master key must land in the windmill-litellm secret"
  }

  assert {
    condition     = strcontains(kubernetes_job_v1.customai[0].spec[0].template[0].spec[0].container[0].command[2], "/api/w/admins/variables/create")
    error_message = "the Job must create the master-key variable before the resource"
  }

  assert {
    condition     = strcontains(kubernetes_job_v1.customai[0].spec[0].template[0].spec[0].container[0].command[2], "$var:u/admin/litellm_master_key")
    error_message = "the customai resource must reference the key as $var, never inline"
  }

  assert {
    condition     = !strcontains(kubernetes_job_v1.customai[0].spec[0].template[0].spec[0].container[0].command[2], "test-master-key")
    error_message = "the master key must not appear in the pod spec command"
  }

  assert {
    condition     = restful_operation.instance_setting["ai_config"].body.value.providers.customai.resource_path == "u/admin/litellm"
    error_message = "ai_config must point at the litellm customai resource"
  }

  assert {
    condition     = restful_operation.instance_setting["ai_config"].body.value.default_model == { provider = "customai", model = "kimi-k3.1-pro" }
    error_message = "the default model must stay a gateway-served Zen id"
  }
}
