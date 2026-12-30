#!/usr/bin/env bash
# t3-terraform-session — issue the node's Terraform bearer session at Nix
# activation and keep its token in a root-installed, user-owned file the
# deploy module reads back over SSH (tf-modules-nix/deploy output
# t3_terraform_token). Runs as root; every t3 call drops to the worker user
# because the session store lives in that user's ~/.t3.
#
# Idempotent: an existing token file plus a live session labelled "terraform"
# carrying settings:write, orchestration:operate and source-control:write is
# kept untouched. Otherwise every "terraform" session is revoked and a fresh
# one issued (720h, the link inactivity horizon). The scope gate reissues
# sessions minted before the GitHub-token resource needed settings:write or
# the project resource needed orchestration:operate + source-control:write.
# The token is never printed — only written to the file (0600, worker user).
#
# usage: t3-terraform-session <t3-bin> <user-name> <home-dir>
set -euo pipefail

[[ $# -eq 3 ]] || { echo "usage: t3-terraform-session <t3-bin> <user-name> <home-dir>" >&2; exit 1; }
T3_BIN="$1"
USER_NAME="$2"
HOME_DIR="$3"
TOKEN_FILE="$HOME_DIR/.config/t3-terraform-token"

as_user() {
  runuser -u "$USER_NAME" -- env HOME="$HOME_DIR" "$T3_BIN" "$@"
}

list="$(as_user auth session list --json 2>/dev/null || echo '[]')"
live="$(printf '%s' "$list" | jq '[.[] | select(.client.label == "terraform" and .expiresAt > (now | todateiso8601) and ((.scopes // []) | index("settings:write") and index("orchestration:operate") and index("source-control:write")))] | length')"

if [[ -s "$TOKEN_FILE" && "$live" -gt 0 ]]; then
  exit 0
fi

# No usable token (first boot, lost file, expired or revoked session): clear
# the old labelled sessions so they cannot accumulate, then issue one fresh.
while IFS= read -r id; do
  [[ -n "$id" ]] || continue
  as_user auth session revoke "$id" >/dev/null 2>&1 || true
done < <(printf '%s' "$list" | jq -r '.[] | select(.client.label == "terraform") | .sessionId')

token="$(as_user auth session issue \
  --scope access:read --scope access:write --scope orchestration:read \
  --scope settings:write --scope orchestration:operate --scope source-control:write \
  --ttl 720h --label terraform --token-only)"
[[ -n "$token" ]] || { echo "t3-terraform-session: empty token issued" >&2; exit 1; }

mkdir -p "$(dirname "$TOKEN_FILE")"
printf '%s' "$token" > "$TOKEN_FILE"
chown "$USER_NAME" "$TOKEN_FILE"
chmod 0600 "$TOKEN_FILE"