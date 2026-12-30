variable "github_orgs" {
  description = <<-EOT
    GitHub accounts (organization or user) whose repositories become T3
    projects on every environment in workspace_roots. THE activation switch:
    the empty default creates nothing. Set in the wrapper unit's env.hcl.
  EOT
  type        = list(string)
  default     = []
}

variable "workspace_roots" {
  description = <<-EOT
    Absolute checkout root per environment slug (the keys of the t3
    provider's environments map). Each repository lands at
    <root>/<owner>/<repo> on that machine, e.g. /Users/<you>/github.com on
    the desktop and /home/admin/github.com on the node. Empty = no projects.
  EOT
  type        = map(string)
  default     = {}
  validation {
    condition     = alltrue([for _, root in var.workspace_roots : startswith(root, "/") && !endswith(root, "/")])
    error_message = "workspace_roots values must be absolute paths without a trailing slash."
  }
}

variable "ignored_repos" {
  description = "Repository full names (owner/name) to skip even though the account lists them."
  type        = list(string)
  default     = []
}

variable "path_overrides" {
  description = <<-EOT
    Repository full name -> relative path under the workspace root, for
    checkouts whose directory differs from the GitHub name (e.g. a repo
    renamed on GitHub while the local folder keeps its old name). The
    override applies on every environment.
  EOT
  type        = map(string)
  default     = {}
}

variable "clone_protocol" {
  description = "Protocol T3 uses to clone missing checkouts: https authenticates with the server's GitHub token (t3_github_token); ssh needs a key on that machine; auto lets T3 choose."
  type        = string
  default     = "https"
  validation {
    condition     = contains(["auto", "ssh", "https"], var.clone_protocol)
    error_message = "clone_protocol must be auto, ssh or https."
  }
}
