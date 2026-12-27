data "github_organization" "org" {
  name = var.github_organization
}

locals {
  all_repo_names = [
    for r in data.github_organization.org.repositories :
    split("/", r)[1]
  ]

  repo_names = [for repo in local.all_repo_names : repo if !(contains(var.ignored_repos, repo))]

  # Everything that receives the fan-out: the organization's repositories
  # (bare names, resolved against the provider owner) plus the explicitly
  # listed outside ones ("owner/name"). The GitHub provider accepts the full
  # "owner/name" form, so one resource definition serves both.
  target_repo_names = distinct(concat(local.repo_names, var.extra_repositories))

  # for_each rejects sensitive maps ("has a sensitive value"), and ranging
  # over a sensitive map — or even keys() of one — taints the pair map.
  # nonsensitive() the NAME lists only (repo/secret/variable names are not
  # secret); the values stay sensitive and are read in the resources below.
  repo_secret_pairs = merge([
    for repo in local.target_repo_names : {
      for secret_name in nonsensitive(keys(var.repo_secrets)) : "${repo}__${secret_name}" => {
        repository  = repo
        secret_name = secret_name
      }
    }
  ]...)

  repo_variable_pairs = merge([
    for repo in local.target_repo_names : {
      for variable_name in nonsensitive(keys(var.repo_variables)) : "${repo}__${variable_name}" => {
        repository    = repo
        variable_name = variable_name
      }
    }
  ]...)
  per_repo_variable_pairs = merge([
    for repo in nonsensitive(keys(var.per_repo_variables)) : {
      for variable_name in nonsensitive(keys(var.per_repo_variables[repo])) : "${repo}__${variable_name}" => {
        repository    = repo
        variable_name = variable_name
        value         = var.per_repo_variables[repo][variable_name]
      }
    } if contains(local.target_repo_names, repo)
  ]...)
}

resource "github_actions_secret" "repo_secret" {
  for_each = local.repo_secret_pairs

  repository  = each.value.repository
  secret_name = each.value.secret_name
  value       = var.repo_secrets[each.value.secret_name]
}

resource "github_actions_variable" "repo_variable" {
  for_each = local.repo_variable_pairs

  repository    = each.value.repository
  variable_name = each.value.variable_name
  value         = var.repo_variables[each.value.variable_name]
}

resource "github_actions_variable" "per_repo_variable" {
  for_each = local.per_repo_variable_pairs

  repository    = each.value.repository
  variable_name = each.value.variable_name
  value         = each.value.value
}

output "repositories" {
  value = local.repo_names
}

# Every "<repo>__<secret>" target of the fan-out, including the repositories
# outside the organization. Names only: no secret values. Proves which repos
# receive the rotated CI key without reading the sensitive map.
output "secret_target_keys" {
  value = keys(local.repo_secret_pairs)
}
