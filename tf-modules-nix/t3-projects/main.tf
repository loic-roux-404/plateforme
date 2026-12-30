# Organization repositories as T3 Code projects on every environment.
# The org list is the activation switch: empty github_orgs (or empty
# workspace_roots) creates nothing. Each repository is registered on each
# environment at <workspace_root>/<owner>/<repo>; t3_project clones it
# through the server's own GitHub token when the folder holds no checkout,
# and adopts an existing checkout (same path) instead of double-registering.
# Sync between machines stays git (push/pull) — T3 matches cross-environment
# projects by repository, not by path.

# GitHub search `user:` matches both organization and personal accounts, so
# one query form covers org-404 (org) and loic-roux-404 (user). Private repos
# appear when var.github_token (the github provider) can see them. Search
# caps at 1000 results per query — far above any account here.
data "github_repositories" "org" {
  for_each = toset(var.github_orgs)
  query    = "user:${each.key}"
}

locals {
  repos = sort(distinct(flatten([
    for d in data.github_repositories.org : d.full_names
  ])))
  active = [for r in local.repos : r if !contains(var.ignored_repos, r)]

  # One project per (environment, repository). path_overrides maps a
  # repository full name to a different relative path under the root —
  # for checkouts whose directory predates a GitHub rename.
  projects = merge([
    for env, root in var.workspace_roots : {
      for r in local.active : "${env}/${r}" => {
        environment    = env
        repository     = r
        title          = split("/", r)[1]
        workspace_root = "${root}/${try(var.path_overrides[r], r)}"
      }
    }
  ]...)
}

resource "t3_project" "repo" {
  for_each = local.projects

  environment    = each.value.environment
  title          = each.value.title
  workspace_root = each.value.workspace_root
  repository     = each.value.repository
  protocol       = var.clone_protocol
}
