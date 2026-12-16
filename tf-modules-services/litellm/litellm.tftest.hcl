# Plan-level proof of the gateway wiring without a cluster: the image already
# carries the model catalog, so the module must only inject credentials and
# expose the API behind master-key auth + TLS.

mock_provider "kubernetes" {}
mock_provider "random" {}

# the master key feeds the secret; pin it so the plan is known
override_resource {
  target          = random_password.master_key
  override_during = plan
  values = {
    result = "test-master-key"
  }
}

run "missing_provider_keys_rejected" {
  command = plan

  variables {
    litellm_hostname            = "litellm.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    opencode_api_key            = ""
    zai_api_key                 = "test"
    alibaba_token_api_key       = "test"
  }

  expect_failures = [kubernetes_secret_v1.litellm]
}

run "gateway_wiring" {
  command = plan

  variables {
    litellm_hostname            = "litellm.example.com"
    cert_manager_cluster_issuer = "letsencrypt-prod"
    opencode_api_key            = "test"
    zai_api_key                 = "test"
    alibaba_token_api_key       = "test"
    registry_username           = "test-user"
    registry_password           = "test-token"
  }

  assert {
    condition     = kubernetes_secret_v1.registry[0].type == "kubernetes.io/dockerconfigjson"
    error_message = "the private GHCR package needs a dockerconfigjson pull secret"
  }

  assert {
    condition     = kubernetes_deployment_v1.litellm.spec[0].template[0].spec[0].image_pull_secrets[0].name == "litellm-ghcr"
    error_message = "the pod must pull with the GHCR secret"
  }

  assert {
    condition = toset(keys(kubernetes_secret_v1.litellm.data)) == toset([
      "OPENCODE_API_KEY",
      "ZAI_API_KEY",
      "ALIBABA_TOKEN_API_KEY",
      "LITELLM_MASTER_KEY",
    ])
    error_message = "the secret must carry exactly the three provider keys and the master key"
  }

  assert {
    condition     = kubernetes_secret_v1.litellm.data.LITELLM_MASTER_KEY == "sk-test-master-key"
    error_message = "the master key must be generated (sk- prefix), never a literal"
  }

  assert {
    condition     = kubernetes_deployment_v1.litellm.spec[0].template[0].spec[0].container[0].image_pull_policy == "Always"
    error_message = "latest tag needs imagePullPolicy Always or pod restarts keep the stale image"
  }

  assert {
    condition     = kubernetes_deployment_v1.litellm.spec[0].template[0].spec[0].container[0].env_from[0].secret_ref[0].name == "litellm-env"
    error_message = "the container must take its credentials from the secret env"
  }

  assert {
    condition     = kubernetes_deployment_v1.litellm.spec[0].strategy[0].type == "Recreate"
    error_message = "single node: no surge pod"
  }

  assert {
    condition     = kubernetes_ingress_v1.litellm.spec[0].rule[0].host == "litellm.example.com"
    error_message = "the ingress must serve the gateway hostname"
  }

  assert {
    condition     = kubernetes_ingress_v1.litellm.metadata[0].annotations["cert-manager.io/cluster-issuer"] == "letsencrypt-prod"
    error_message = "TLS must come from the cluster issuer"
  }

  assert {
    condition     = kubernetes_ingress_v1.litellm.spec[0].tls[0].secret_name == "litellm.example.com-tls"
    error_message = "the ingress must reference its TLS secret"
  }

  assert {
    condition     = output.litellm_url == "https://litellm.example.com"
    error_message = "the URL output must be the TLS base URL clients point at"
  }
}