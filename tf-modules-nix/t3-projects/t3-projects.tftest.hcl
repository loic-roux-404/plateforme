# Plan-level proof of the org-repo fan-out: the org list gates activation,
# every repository lands on every environment, ignored_repos and
# path_overrides reshape the set. No GitHub call, no T3 server (mock
# providers; data sources overridden per run).
mock_provider "t3" {}
mock_provider "github" {}

run "empty_org_list_creates_nothing" {
  command = plan
  assert {
    condition     = length(t3_project.repo) == 0
    error_message = "the empty default org list must create no projects"
  }
}

run "org_list_fans_out_per_environment" {
  command = plan
  variables {
    github_orgs = ["org-404", "loic-roux-404"]
    workspace_roots = {
      desktop          = "/Users/operator/github.com"
      contabo-master-0 = "/home/admin/github.com"
    }
  }
  override_data {
    target = data.github_repositories.org["org-404"]
    values = { full_names = ["org-404/alpha", "org-404/beta"] }
  }
  override_data {
    target = data.github_repositories.org["loic-roux-404"]
    values = { full_names = ["loic-roux-404/gamma"] }
  }
  assert {
    condition     = length(t3_project.repo) == 6
    error_message = "3 repositories on 2 environments must derive 6 projects"
  }
  assert {
    condition = (
      t3_project.repo["desktop/org-404/alpha"].workspace_root == "/Users/operator/github.com/org-404/alpha"
      && t3_project.repo["contabo-master-0/org-404/alpha"].workspace_root == "/home/admin/github.com/org-404/alpha"
    )
    error_message = "each project must land under its environment's root at owner/repo"
  }
  assert {
    condition = (
      t3_project.repo["desktop/loic-roux-404/gamma"].title == "gamma"
      && t3_project.repo["desktop/loic-roux-404/gamma"].repository == "loic-roux-404/gamma"
    )
    error_message = "title is the repo name; repository stays the full name"
  }
}

run "ignored_repos_and_path_overrides" {
  command = plan
  variables {
    github_orgs     = ["org-404", "loic-roux-404"]
    ignored_repos   = ["org-404/beta"]
    path_overrides  = { "loic-roux-404/gamma" = "loic-roux-404/gamma-checkout" }
    workspace_roots = {
      desktop          = "/Users/operator/github.com"
      contabo-master-0 = "/home/admin/github.com"
    }
  }
  override_data {
    target = data.github_repositories.org["org-404"]
    values = { full_names = ["org-404/alpha", "org-404/beta"] }
  }
  override_data {
    target = data.github_repositories.org["loic-roux-404"]
    values = { full_names = ["loic-roux-404/gamma"] }
  }
  assert {
    condition     = length(t3_project.repo) == 4 && !contains(keys(t3_project.repo), "desktop/org-404/beta")
    error_message = "ignored_repos must drop the repository on every environment"
  }
  assert {
    condition = (
      t3_project.repo["desktop/loic-roux-404/gamma"].workspace_root == "/Users/operator/github.com/loic-roux-404/gamma-checkout"
      && t3_project.repo["contabo-master-0/loic-roux-404/gamma"].workspace_root == "/home/admin/github.com/loic-roux-404/gamma-checkout"
    )
    error_message = "path_overrides must apply on every environment"
  }
}

run "relative_workspace_root_refused" {
  command = plan
  variables {
    github_orgs     = ["org-404"]
    workspace_roots = { desktop = "github.com" }
  }
  expect_failures = [var.workspace_roots]
}
