terraform {
  required_providers {
    external = {
      source  = "hashicorp/external"
      version = "2.4.2"
    }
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
    tls = {
      source  = "hashicorp/tls"
      version = "4.4.2"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "5.14.0"
    }
  }
}

# OpenBao credential view, mesh-only (no public ingress). Logs in as the
# bootstrap userpass admin the paas layer's self-init created, so the contents
# are writable on the very first apply, before any UI login. Applies need the
# runner on the mesh. With var.openbao null the module has no resources and
# this provider is never configured — but resources already in state cannot
# be destroyed without a reachable server (state rm first, see docs).
provider "vault" {
  address = try(var.openbao.address, "https://127.0.0.1:8200")

  auth_login_userpass {
    username = try(var.openbao.username, "admin")
    password = try(var.openbao.password, "")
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
        token  = var.enable_windmill ? try(module.openbao_credentials[0].values["windmill"].superadmin_secret, random_password.windmill_superadmin[0].result) : ""
        scheme = "Bearer"
      }
    }
  }
}

# Supabase REST APIs, mesh-only (Kong on supabase.mesh.<domain>). apikey
# header passes Kong key-auth; Bearer sb_secret_ is the service_role identity
# GoTrue/storage/pg-meta authorize against. Consumes the supabase module
# output — no cycle, that module never uses the restful provider.
provider "restful" {
  alias    = "supabase"
  base_url = "https://supabase.mesh.${var.paas_base_domain}"
  header = {
    apikey = var.enable_supabase ? module.supabase[0].supabase_secret_key_seed : ""
  }
  security = {
    http = {
      token = {
        token  = var.enable_supabase ? module.supabase[0].supabase_secret_key_seed : ""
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
