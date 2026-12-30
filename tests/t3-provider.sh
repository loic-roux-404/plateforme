#!/usr/bin/env bash
# Integration test for terraform-provider-t3 + tf-modules-nix/t3-environments:
# two throwaway `t3 serve` instances on loopback (scratch base dirs), a real
# terraform apply / idempotent plan / destroy through the module. No SSH, no
# real Mac server, no node, no cluster. Needs nix, t3 and terraform on PATH
# (nix develop). The provider binary comes from `nix build .#t3-provider`.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d /tmp/t3-provider-test.XXXXXX)"
PIDS=()
cleanup() {
  for pid in ${PIDS[@]+"${PIDS[@]}"}; do kill "$pid" 2>/dev/null || true; done
  rm -rf "$TMP"
}
trap cleanup EXIT

PROVIDER_BIN="$(nix build "$REPO#t3-provider" --no-link --print-out-paths)/bin"
export TF_CLI_CONFIG_FILE="$TMP/cli.tfrc"
cat > "$TF_CLI_CONFIG_FILE" <<EOF
provider_installation {
  dev_overrides {
    "loic-roux-404/t3" = "$PROVIDER_BIN"
  }
  direct {}
}
EOF

# Two scratch servers. environmentName is seeded the way Nix owns it
# (programs.t3code.userSettings.environmentName); linkedEnvironmentsEnabled
# is the Labs flag both sides need for peer links.
start_server() {
  local name="$1" port="$2"
  local dir="$TMP/$name"
  mkdir -p "$dir/userdata"
  cat > "$dir/userdata/settings.json" <<EOF
{"linkedEnvironmentsEnabled": true, "environmentName": "$name"}
EOF
  t3 serve --base-dir "$dir" --host 127.0.0.1 --port "$port" --no-browser \
    >"$dir/log" 2>&1 &
  PIDS+=($!)
  for _ in $(seq 1 60); do
    if curl -sf -o /dev/null "http://127.0.0.1:$port/api/info" 2>/dev/null \
      || [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/api/info")" != "000" ]; then
      return 0
    fi
    sleep 0.5
  done
  echo "server $name never came up" >&2
  exit 1
}
start_server env-a 3798
start_server env-b 3799

token_a="$(t3 auth session issue --base-dir "$TMP/env-a" --scope access:read --scope access:write --scope orchestration:read --scope settings:write --scope orchestration:operate --scope source-control:write --ttl 10m --label test --token-only)"
token_b="$(t3 auth session issue --base-dir "$TMP/env-b" --scope access:read --scope access:write --scope orchestration:read --scope settings:write --scope orchestration:operate --scope source-control:write --ttl 10m --label test --token-only)"

# A local bare repository exercises the clone path without GitHub: the
# project resource clones it through the server's sourceControl.cloneRepository.
git init --bare -q "$TMP/origin.git"

# Scratch copy with the module as the ROOT: its nested ../t3-projects source
# must stay inside the package, and a local child source would make the
# module directory its own package (the wrapper's git:: source has the whole
# repo as the package, so the sibling is fine there).
mkdir -p "$TMP/modules"
cp -R "$REPO/tf-modules-nix/t3-environments" "$REPO/tf-modules-nix/t3-projects" "$TMP/modules/"
TF_DIR="$TMP/modules/t3-environments"
cat > "$TF_DIR/integration.tfvars" <<EOF
environments = {
  env-a = { name = "env-a", url = "http://127.0.0.1:3798", exposure = "private" }
  env-b = { name = "env-b", url = "http://127.0.0.1:3799", exposure = "private" }
}
tokens = {
  env-a = "$token_a"
  env-b = "$token_b"
}
github_tokens = {
  env-a = "ghp-test-a"
  env-b = "ghp-test-b"
}
inbound_ceilings = {
  env-b = { "env-a" = "read-only" }
}
machine_links = {
  a-b = {
    source          = "env-a"
    target          = "env-b"
    direction       = "outbound"
    outbound_access = "read-only"
  }
}
EOF

# Project resources live in the root config next to the module's own
# provider block (same default t3 provider).
cat > "$TF_DIR/integration-extra.tf" <<EOF
resource "t3_project" "scratch" {
  environment    = "env-a"
  title          = "tf-scratch"
  workspace_root = "$TMP/ws/scratch"
}

resource "t3_project" "cloned" {
  environment    = "env-a"
  title          = "tf-cloned"
  workspace_root = "$TMP/ws/cloned"
  remote_url     = "$TMP/origin.git"
}
EOF

tf() { terraform -chdir="$TF_DIR" "$@" -var-file=integration.tfvars; }
tf init -backend=false >/dev/null

# Apply creates the link (mint on env-b over HTTP, link on env-a over WS).
tf apply -auto-approve -input=false >/dev/null
links="$(t3 environment list --base-dir "$TMP/env-a" --json)"
echo "$links" | jq -e 'length == 1 and .[0].access == "read-only"' >/dev/null \
  || { echo "apply: expected one read-only link on env-a, got: $links" >&2; exit 1; }

# GitHub token landed in the server's source-control settings (value moved
# to the secret store, redacted in settings.json — check the key, not value).
jq -e '.sourceControlHosts.github.tokens | has("github.com")' "$TMP/env-a/userdata/settings.json" >/dev/null \
  || { echo "apply: no github.com token in env-a settings" >&2; exit 1; }

# Projects registered on env-a; the clone produced a real checkout.
projects="$(curl -sf -H "Authorization: Bearer $token_a" http://127.0.0.1:3798/api/projects)"
echo "$projects" | jq -e '.projects | length == 2' >/dev/null \
  || { echo "apply: expected two projects on env-a, got: $projects" >&2; exit 1; }
[ -d "$TMP/ws/cloned/.git" ] || { echo "apply: clone left no .git in ws/cloned" >&2; exit 1; }

# Re-plan is a no-op while the link is unexpired and unchanged; it also
# proves the GitHub-token Read finds both tokens present (redacted reads)
# and the project Read refreshes both registrations without drift.
set +e
tf plan -detailed-exitcode -input=false >/dev/null 2>&1
plan_rc=$?
set -e
[ "$plan_rc" -eq 0 ] || { echo "idempotent plan: exit $plan_rc (want 0)" >&2; exit 1; }

# Destroy unlinks and ends the session at the peer; projects unregister but
# the checkouts stay on disk (project.delete never removes files).
tf destroy -auto-approve -input=false >/dev/null
links="$(t3 environment list --base-dir "$TMP/env-a" --json)"
echo "$links" | jq -e 'length == 0' >/dev/null \
  || { echo "destroy: link still present on env-a: $links" >&2; exit 1; }
projects="$(curl -sf -H "Authorization: Bearer $token_a" http://127.0.0.1:3798/api/projects)"
echo "$projects" | jq -e '.projects | length == 0' >/dev/null \
  || { echo "destroy: projects still present on env-a: $projects" >&2; exit 1; }
[ -d "$TMP/ws/scratch" ] && [ -d "$TMP/ws/cloned/.git" ] \
  || { echo "destroy: workspace files were removed" >&2; exit 1; }

echo "t3-provider tests passed: apply, idempotent plan, destroy over the orchestration API (links + GitHub tokens + projects)"