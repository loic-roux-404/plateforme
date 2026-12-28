terraform {
  required_version = ">= 1.9" # cross-variable validation in variable "enable_mesh"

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
      version = "~> 6.13"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.13"
    }
    netbird = {
      source  = "netbirdio/netbird"
      version = "0.0.11"
    }
    # NetBird-Only reverse-proxy services: the netbird provider (0.0.11 and
    # main) has no private/access_groups fields, so service CRUD goes
    # straight to the management API.
    restful = {
      source  = "magodo/restful"
      version = "0.26.0"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "5.14.0"
    }
    # Discord alert objects (channel + webhook) for the observability stack.
    discord = {
      source  = "Lucky3028/discord"
      version = "2.7.0"
    }
  }
}

# Discord bot token. Empty when Discord alerting is off is fine: the discord
# module is counted off and no resources exist.
provider "discord" {
  token = var.discord_bot_token != "" ? var.discord_bot_token : null
}

# OpenBao credential store, mesh-only. Logs in as the bootstrap userpass admin
# the server's self-init created, so the paas layer can seed and read credentials
# before any human login. The certificate wait in netbird-proxy guarantees the
# mesh host is serving TLS by the time this provider is used.
provider "vault" {
  address = local.openbao ? "https://openbao.${local.mesh_domain}" : "https://127.0.0.1:8200"

  auth_login_userpass {
    username = "admin"
    password = local.openbao ? module.openbao[0].connection.password : ""
  }
}

# GitHub org management — configured at the root so the github_* modules
# stay count/for_each-capable (module-local providers forbid it). Empty token
# + owner when enable_github_integration = false is fine: no resources exist.
provider "github" {
  owner = var.github_organization
  token = var.github_token != "" ? var.github_token : null
}

# The repo hosting terraform-apply.yml is user-owned, outside the org. The
# github provider takes the owner from its configuration ("owner/name" in a
# repository argument becomes "<owner>/owner/name" and 404s), so publishing
# the CI secrets there needs this second, aliased provider. Falls back to the
# org owner when unset, so an unused alias is still a valid configuration.
provider "github" {
  alias = "ci_extra"
  owner = var.netbird_ci_extra_secret_owner != "" ? var.netbird_ci_extra_secret_owner : var.github_organization
  token = var.github_token != "" ? var.github_token : null
}

# NetBird CI setup keys. With the mesh on, the token alone creates the key;
# the GitHub integration only decides whether it is written to the org's repos.
provider "netbird" {
  token = var.netbird_api_token
}

# NetBird management REST API (Authorization: Token <PAT>). Empty token when
# the mesh is off is fine: no restful resources exist then.
provider "restful" {
  base_url = var.netbird_management_url
  security = {
    http = {
      token = {
        token  = var.netbird_api_token
        scheme = "Token"
      }
    }
  }
}

# Contabo S3-compatible object storage via the AWS provider.
provider "aws" {
  region     = var.object_storage.region
  access_key = var.object_storage.access_key
  secret_key = var.object_storage.secret_key

  skip_credentials_validation = true
  skip_requesting_account_id  = true
  skip_region_validation      = true
  skip_metadata_api_check     = true

  s3_use_path_style = true # Contabo S3 requires path-style, not virtual-hosted

  endpoints {
    s3 = var.object_storage.s3_url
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
}
