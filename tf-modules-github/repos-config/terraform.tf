
terraform {
  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.0"
      # The owner is part of the provider configuration, so repositories under
      # a second owner need a second, aliased provider passed in by the root.
      configuration_aliases = [github.ci_extra]
    }
  }
}

# provider "github" is configured by the root module (tf-root-paas) — a
# module-local provider config forbids count/for_each on module calls.
