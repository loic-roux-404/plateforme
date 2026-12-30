terraform {
  # Cross-variable validation (machine_links references environments) needs 1.9.
  required_version = ">=1.9"
  required_providers {
    t3 = {
      source = "loic-roux-404/t3"
    }
    github = {
      source = "integrations/github"
    }
  }
}