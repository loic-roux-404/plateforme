variable "github_organization" {
  description = "GitHub organization whose repositories receive the secrets/variables."
  type        = string
  default     = "org-404"
}

variable "github_token" {
  description = "GitHub API token able to manage repository secrets and variables."
  type        = string
  sensitive   = true
}

variable "repo_secrets" {
  type        = map(string)
  default     = {}
  description = "Secrets to create on every repository returned by this module. Map keys are secret names and values are secret values."
}

variable "repo_variables" {
  type        = map(string)
  default     = {}
  description = "Variables to create on every repository returned by this module. Map keys are variable names and values are variable values."
}

variable "per_repo_variables" {
  type        = map(map(string))
  default     = {}
  description = "Variables to create on specific repositories only. Outer map key is the repository name, inner map keys are variable names."
}

variable "ignored_repos" {
  description = "Repository names skipped when publishing secrets/variables."
  default     = [".github", "plateforme", "secrets"]
}

variable "extra_repositories" {
  type        = list(string)
  default     = []
  description = <<-EOT
    Bare repository names under the OTHER owner (the github.ci_extra provider
    the root passes) that receive the same secrets and variables — e.g. the
    user-owned repo hosting the terraform-apply workflow. The owner comes from
    that provider's configuration, never from these names. github_token must
    be able to manage them.
  EOT

  validation {
    condition     = alltrue([for r in var.extra_repositories : can(regex("^[A-Za-z0-9_.-]+$", r))])
    error_message = "extra_repositories entries must be bare repository names (the owner comes from the github.ci_extra provider)."
  }
}
