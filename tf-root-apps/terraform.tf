terraform {
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "3.1.1"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.0.1"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.6.1"
    }
    github = {
      source  = "integrations/github"
      version = "~> 6.0"
    }
    restful = {
      source  = "magodo/restful"
      version = "0.26.0"
    }
  }
}

# windmill API, mesh-only (the admin UI has no public ingress). Bearer is the
# generated SUPERADMIN_SECRET the windmill server pod also receives, so the
# restful calls authenticate on the very first apply, before any UI login.
# Applies need the runner on the mesh.
provider "restful" {
  base_url = "https://windmill.mesh.${var.paas_base_domain}"
  security = {
    http = {
      token = {
        token  = var.enable_windmill ? random_password.windmill_superadmin[0].result : ""
        scheme = "Bearer"
      }
    }
  }
}

provider "kubernetes" {
  host                   = "https://${var.k3s_endpoint}:${var.k3s_port}"
  cluster_ca_certificate = var.k3s_config.cluster_ca_certificate
  client_certificate     = var.k3s_config.client_certificate
  client_key             = var.k3s_config.client_key
}

provider "helm" {
  kubernetes = {
    host                   = "https://${var.k3s_endpoint}:${var.k3s_port}"
    cluster_ca_certificate = var.k3s_config.cluster_ca_certificate
    client_certificate     = var.k3s_config.client_certificate
    client_key             = var.k3s_config.client_key
  }
  registries = [
    {
      url      = "oci://ghcr.io"
      username = var.github_username
      password = var.github_token
    }
  ]

}
