variable "github_organization" {
  description = "GitHub organization that owns the team."
  type        = string
  default     = "org-404"
}

variable "github_team" {
  description = "Slug of the GitHub team to manage."
  type        = string
  default     = "ops-team-staging"
}

variable "github_token" {
  description = "GitHub API token able to manage organization teams."
  type        = string
  sensitive   = true
}

variable "description" {
  description = "Description set on the GitHub team."
  type        = string
  default     = "Team"
}

variable "roles" {
  description = "Roles granted to the team."
  type        = list(string)
  default     = ["admin", "member"]
}
