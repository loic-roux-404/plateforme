#!/usr/bin/env bash
# Fake-state test for scripts/t3-terraform-session.sh: no real t3, no root.
# A fake t3 keeps sessions in $HOME/.fake-t3-sessions.json; a fake runuser
# drops the privilege step. Covers: first issue, idempotent keep, lost-file
# reissue (old session revoked), expired-session reissue, scope-gate reissue
# (a live session without settings:write predates the GitHub-token resource;
# one without orchestration:operate predates the project resource).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO/scripts/t3-terraform-session.sh"
TMP="$(mktemp -d /tmp/t3-terraform-session-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/home/.config"

cat > "$BIN/t3" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
STATE="$HOME/.fake-t3-sessions.json"
[ -f "$STATE" ] || echo '[]' > "$STATE"
case "$1 $2 $3" in
  "auth session list")
    cat "$STATE" ;;
  "auth session issue")
    label=""; scopes="[]"; shift 3
    while [ $# -gt 0 ]; do
      case "$1" in
        --label) label="$2"; shift 2 ;;
        --scope) scopes="$(jq --arg s "$2" '. + [$s]' <<<"$scopes")"; shift 2 ;;
        --token-only) shift ;;
        *) shift ;;
      esac
    done
    COUNTER="$HOME/.fake-t3-counter"
    n=$(( $(cat "$COUNTER" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$COUNTER"
    tok="tok-$n"
    jq --arg id "sid-$n" --arg label "$label" --arg tok "$tok" --argjson scopes "$scopes" \
      '. + [{sessionId:$id, client:{label:$label}, scopes:$scopes, expiresAt:"2099-01-01T00:00:00.000Z", token:$tok}]' \
      "$STATE" > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"
    printf '%s' "$tok" ;;
  "auth session revoke")
    jq --arg id "$4" '[.[] | select(.sessionId != $id)]' "$STATE" > "$STATE.tmp" \
      && mv "$STATE.tmp" "$STATE" ;;
  *) echo "fake t3: unhandled $*" >&2; exit 1 ;;
esac
EOF

cat > "$BIN/runuser" <<'EOF'
#!/usr/bin/env bash
# runuser -u USER -- CMD... : drop the privilege step, keep the command.
shift 3
exec "$@"
EOF
chmod +x "$BIN/t3" "$BIN/runuser"

export PATH="$BIN:$PATH"
export HOME="$TMP/home"
TOKEN_FILE="$HOME/.config/t3-terraform-token"

run() { bash "$SCRIPT" "$BIN/t3" "$(id -un)" "$HOME"; }

# 1. First boot: issues and writes the token, 0600.
run
[ -s "$TOKEN_FILE" ] || { echo "first run: no token file" >&2; exit 1; }
[ "$(stat -c '%a' "$TOKEN_FILE" 2>/dev/null || stat -f '%Lp' "$TOKEN_FILE")" = "600" ] \
  || { echo "first run: token file not 0600" >&2; exit 1; }
[ "$(cat "$TOKEN_FILE")" = "tok-1" ] || { echo "first run: wrong token" >&2; exit 1; }

# 2. Second activation: keeps file and session, no new issue.
run
[ "$(cat "$TOKEN_FILE")" = "tok-1" ] || { echo "keep: token rotated" >&2; exit 1; }
[ "$(jq 'length' "$HOME/.fake-t3-sessions.json")" = "1" ] \
  || { echo "keep: session count changed" >&2; exit 1; }

# 3. Lost token file: reissue and revoke the old labelled session.
rm "$TOKEN_FILE"
run
[ "$(cat "$TOKEN_FILE")" = "tok-2" ] || { echo "lost file: not reissued" >&2; exit 1; }
jq -e '[.[] | select(.sessionId == "sid-1")] | length == 0' "$HOME/.fake-t3-sessions.json" >/dev/null \
  || { echo "lost file: old session not revoked" >&2; exit 1; }

# 4. Expired session with the file present: reissue.
jq '[.[] | .expiresAt = "2020-01-01T00:00:00.000Z"]' "$HOME/.fake-t3-sessions.json" > "$TMP/s" \
  && mv "$TMP/s" "$HOME/.fake-t3-sessions.json"
run
[ "$(cat "$TOKEN_FILE")" = "tok-3" ] || { echo "expired: not reissued" >&2; exit 1; }

# 5. Live session without settings:write (pre-GitHub-token scope set): reissue.
jq '[.[] | .scopes = ["access:read","access:write","orchestration:read"]]' "$HOME/.fake-t3-sessions.json" > "$TMP/s" \
  && mv "$TMP/s" "$HOME/.fake-t3-sessions.json"
run
[ "$(cat "$TOKEN_FILE")" = "tok-4" ] || { echo "scope gate: not reissued" >&2; exit 1; }
jq -e '.[0].scopes | index("settings:write") and index("orchestration:operate") and index("source-control:write")' \
  "$HOME/.fake-t3-sessions.json" >/dev/null \
  || { echo "scope gate: new session lacks the project scopes" >&2; exit 1; }

# 6. Live session with settings:write but without orchestration:operate
# (pre-project-resource scope set): reissue.
jq '[.[] | .scopes = ["access:read","access:write","orchestration:read","settings:write","source-control:write"]]' \
  "$HOME/.fake-t3-sessions.json" > "$TMP/s" && mv "$TMP/s" "$HOME/.fake-t3-sessions.json"
run
[ "$(cat "$TOKEN_FILE")" = "tok-5" ] || { echo "project scope gate: not reissued" >&2; exit 1; }

echo "t3-terraform-session tests passed: first issue, keep, lost-file reissue + revoke, expired reissue, scope-gate reissue (github + project scopes)"