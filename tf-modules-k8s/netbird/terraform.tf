terraform {
  required_providers {
    netbird = {
      source = "netbirdio/netbird"
    }
    # NetBird-Only reverse-proxy services: the netbird provider (0.0.11 and
    # main) has no private/access_groups fields, so service CRUD goes
    # straight to the management API.
    restful = {
      source = "magodo/restful"
    }
    time = {
      source = "hashicorp/time"
    }
  }
}