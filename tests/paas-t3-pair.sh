#!/usr/bin/env bash
# Fake-state test for paas t3 pair; no real T3, SSH, Nix or cloud state.
set -euo pipefail
# shellcheck disable=SC2016 # fake command source is intentionally literal
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d /tmp/paas-t3-pair-test.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"
mkdir -p "$BIN" "$TMP/wrapper/terragrunt/paas/contabo" "$TMP/wrapper/terragrunt/cloud/contabo"
ln -s "$(command -v jq)" "$BIN/jq"
printf '%s\n' '{"nodes":{"plateforme":{"locked":{"rev":"test-rev"}}}}' > "$TMP/wrapper/flake.lock"
: > "$TMP/wrapper/terragrunt/paas/contabo/terragrunt.hcl"
: > "$TMP/wrapper/terragrunt/cloud/contabo/terragrunt.hcl"

# node_ip and base_domain both go through cmd_tg (terragrunt output) — the
# fake nix answers per output name, no state file involved.
# shellcheck disable=SC2016
printf '%s\n' '#!/usr/bin/env bash' 'if [[ " $* " == *" develop "* ]]; then' '  case " $* " in' '    *" node_ip"*) printf "192.0.2.10\\n" ;;' '    *" dex_hostname"*) printf "dex.example.com\\n" ;;' '  esac' '  exit 0' 'fi' 'exit 0' > "$BIN/nix"
# shellcheck disable=SC2016
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "$*" >> "$FAKE_SSH_LOG"' 'printf "%s\\n" "{\"credential\":\"TEST-CODE\",\"expiresAt\":\"2026-12-25T00:00:00Z\",\"pairUrl\":\"https://t3.mesh.example.com/pair#token=TEST-CODE\"}"' > "$BIN/ssh"
# shellcheck disable=SC2016
printf '%s\n' '#!/usr/bin/env bash' 'case "$1 $2" in' '  "environment list")' '    if [[ ${FAKE_LINKED:-0} == 1 ]]; then printf "[{\"baseUrl\":\"https://t3.mesh.example.com\"}]\\n"; else printf "[]\\n"; fi ;;' '  "environment link") printf "%s\\n" "$*" >> "$FAKE_T3_LOG" ;;' '  *) exit 2 ;;' 'esac' > "$BIN/t3"
chmod +x "$BIN/nix" "$BIN/ssh" "$BIN/t3"
# shellcheck disable=SC2016
printf '%s\n' '#!/usr/bin/env bash' 'printf "Daemon status: %s\\nManagement: %s\\n" "$FAKE_NETBIRD_STATUS" "$FAKE_NETBIRD_STATUS"' > "$BIN/netbird"
# shellcheck disable=SC2016
printf '%s\n' '#!/usr/bin/env bash' 'printf "%s\\n" "$*" >> "$FAKE_SUDO_LOG"' > "$BIN/sudo"
chmod +x "$BIN/netbird" "$BIN/sudo"

run_pair() {
  local linked="$1" status="${2:-Connected}"
  PAAS_ROOT="$TMP/wrapper" PATH="$BIN:/usr/bin:/bin" SOPS_AGE_KEY=test \
    FAKE_LINKED="$linked" FAKE_NETBIRD_STATUS="$status" FAKE_SSH_LOG="$TMP/ssh.log" \
    FAKE_T3_LOG="$TMP/t3.log" FAKE_SUDO_LOG="$TMP/sudo.log" \
    bash "$REPO/skeleton/paas" t3 pair contabo
}

: > "$TMP/ssh.log"
: > "$TMP/t3.log"
run_pair 0 > "$TMP/link.out" 2>&1
grep -q -- '--pairing-code TEST-CODE --access approval-required' "$TMP/t3.log"
grep -q -- '--base-url' "$TMP/ssh.log"
if grep -q 'TEST-CODE' "$TMP/link.out"; then
  printf 'pairing credential leaked to stdout\n' >&2
  exit 1
fi
run_pair 1 > "$TMP/skip.out" 2>&1
grep -q 'already linked' "$TMP/skip.out"
[[ $(wc -l < "$TMP/ssh.log") -eq 1 ]]
: > "$TMP/sudo.log"
run_pair 1 SessionExpired > "$TMP/expired.out" 2>&1
grep -q 'netbird up --disable-auto-connect=false' "$TMP/sudo.log"
grep -q 'already linked' "$TMP/expired.out"
printf 'paas t3 pair tests passed: link, no token in stdout, idempotent skip, NetBird recovery\n'
