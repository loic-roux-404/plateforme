terraform {
  required_version = ">=1.9"
  required_providers {
    time = {
      source = "hashicorp/time"
    }
    local = {
      source = "hashicorp/local"
    }
    gandi = {
      source = "go-gandi/gandi"
    }
    libvirt = {
      source = "dmacvicar/libvirt"
    }
    netbird = {
      source = "netbirdio/netbird"
    }
  }
}

provider "netbird" {
  token = var.netbird_api_token
}

provider "gandi" {
  personal_access_token = var.gandi_token
}
