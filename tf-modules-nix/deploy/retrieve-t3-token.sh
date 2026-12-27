#!/usr/bin/env bash
# Read the node's Terraform bearer token (written by the t3TerraformSession
# activation script) over the deploy's existing SSH. Missing file = no T3
# worker on this node: return an empty token, never fail the plan. The token
# travels only into the sensitive t3_terraform_token output.
set -euo pipefail

eval "$(jq -r '@sh "user=\(.user) host=\(.host) opts=\(.ssh_options) key=\(.identity_file) path=\(.token_path)"')"

token=""
# shellcheck disable=SC2154,SC2086 # vars assigned by eval; opts word-splits
if out="$(ssh $opts -i "$key" "$user@$host" "cat '$path' 2>/dev/null")"; then
  token="$out"
fi

jq -n --arg token "$token" '{"token": $token}'