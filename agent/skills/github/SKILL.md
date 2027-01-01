---
name: github
description: Use when a GitHub operation needs the gh CLI or gh API, including issues, pull requests, repositories, releases, Actions, search or raw file access.
---

# Replacing GitHub MCP tools with `gh` / `gh api`

Every tool exposed by the GitHub MCP server can be replaced by the GitHub CLI.
Use `gh` subcommands first; fall back to `gh api` (REST) or `gh api graphql`
for anything without a dedicated subcommand. Assume `o`/`r` = owner/repo, `n` = issue/PR number.
Add `--jq` / `--json` + `--template` to shape output and keep agent context small.

## Direct gh subcommands

| MCP tool | gh equivalent |
|---|---|
| add_issue_comment | `gh issue comment <n> -b "..."` / `gh pr comment <n> -b "..."` |
| create_pull_request | `gh pr create --title "..." --body "..."` |
| create_repository | `gh repo create <name> --private` |
| fork_repository | `gh repo fork <owner/repo>` |
| get_latest_release | `gh release view` |
| get_release_by_tag | `gh release view <tag>` |
| issue_read | `gh issue view <n> --comments --json title,body,labels,assignees` |
| issue_write | `gh issue create` / `gh issue edit <n>` |
| list_issues | `gh issue list --json number,title,state,labels` |
| list_pull_requests | `gh pr list --json number,title,author,state` |
| list_releases | `gh release list` |
| merge_pull_request | `gh pr merge <n> --squash` |
| pull_request_read | `gh pr view <n> --json ...` · `gh pr diff <n>` · `gh pr checks <n>` |
| pull_request_review_write | `gh pr review <n> --approve` / `--request-changes -b "..."` |
| update_pull_request | `gh pr edit <n> --title ... --add-label ...` |
| search_code | `gh search code "symbol repo:owner/name"` |
| search_commits | `gh search commits "query"` |
| search_issues | `gh search issues "query"` (no semantic matching; keyword syntax) |
| search_pull_requests | `gh search prs "author:x is:open"` |
| search_repositories | `gh search repos "topic:kubernetes"` |
| search_users | `gh search users "username"` |

## gh api (REST)

| MCP tool | gh api equivalent |
|---|---|
| get_me | `gh api user` |
| get_commit | `gh api repos/{o}/{r}/commits/{sha}` |
| get_file_contents | `gh api repos/{o}/{r}/contents/{path} -H "Accept: application/vnd.github.raw"` |
| get_label | `gh api repos/{o}/{r}/labels/{name}` |
| get_tag | `gh api repos/{o}/{r}/git/ref/tags/{tag}` |
| get_teams | `gh api user/teams` |
| get_team_members | `gh api orgs/{org}/teams/{slug}/members` |
| list_branches | `gh api repos/{o}/{r}/branches --paginate` |
| list_commits | `gh api repos/{o}/{r}/commits -f per_page=100` |
| list_tags | `gh api repos/{o}/{r}/tags` |
| list_repository_collaborators | `gh api repos/{o}/{r}/collaborators` |
| create_branch | `gh api repos/{o}/{r}/git/refs -f ref=refs/heads/<branch> -f sha=<base_sha>` |
| create_or_update_file | `gh api repos/{o}/{r}/contents/{path} -X PUT -f message=... -f content=<base64>` |
| delete_file | `gh api repos/{o}/{r}/contents/{path} -X DELETE -f sha=<file_sha> -f message=...` |
| add_reply_to_pull_request_comment | `gh api repos/{o}/{r}/pulls/{n}/comments/{id}/replies -f body=...` |
| add_comment_to_pending_review | `gh api repos/{o}/{r}/pulls/{n}/reviews/{review_id}/comments -f body=... -f path=... -F line=N` |
| update_issue_comment | `gh api repos/{o}/{r}/issues/comments/{id} -X PATCH -f body=...` |
| update_pull_request_branch | `gh api repos/{o}/{r}/pulls/{n}/update-branch -X PUT` |
| sub_issue_write | `gh api repos/{o}/{r}/issues/{n}/sub_issues -F sub_issue_id=<id>` |
| request_copilot_review | `gh api repos/{o}/{r}/pulls/{n}/requested_reviewers -f "reviewers[]=copilot-pull-request-reviewer[bot]"` |
| push_files | `git commit && git push`, or GraphQL `createCommitOnBranch` for remote-only multi-file commits |

## GraphQL-only (gh api graphql)

- list_issue_types: `gh api graphql -f query='query($org:String!){ organization(login:$org){ issueTypes(first:25){ nodes{ id name } } } }' -f org=<org>`
  (REST alternative where enabled: `gh api orgs/{org}/issue-types`)
- list_issue_fields: ProjectsV2 / org issue fields — GraphQL only
- run_secret_scanning: no equivalent; use `gitleaks detect` / `trufflehog` locally,
  `gh api repos/{o}/{r}/secret-scanning/alerts` for repo alerts
- ui_get: MCP-app plumbing, no CLI counterpart

## Practical notes

- Pagination: `gh api --paginate --slurp` for >100 results; `--paginate` alone concatenates JSON objects.
- Use `-q/--jq` to keep responses tiny in agent context, e.g. `gh pr list --json number,title -q '.[] | "\(.number) \(.title)"'`.
- `gh` subcommands infer owner/repo from the git remote; `gh api` does not — pass the path explicitly.
- Auth: `gh auth token` reuses the same credential store; scopes already cover what MCP's PAT did.
