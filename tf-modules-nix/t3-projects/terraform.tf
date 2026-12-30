terraform {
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
