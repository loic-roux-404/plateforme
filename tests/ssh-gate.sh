#!/usr/bin/env bash
# Tests for the public SSH gate (sops template `sshgate.nft` in
# nixos/deploy.nix): one Docker integration run, skipped when no daemon answers.
# DOCKER_HOST defaults to the repo's linux-builder.
# The ruleset is read from the NixOS configuration itself (deploy-contabo with
# the gate forced on) and rendered the way sops-nix renders it: the placeholder
# is replaced by the allowlist value.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$HERE/..
TMP=$(mktemp -d)
FAILS=0

pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILS=$((FAILS + 1)); }

# The placeholder comes on the first line, the unrendered ruleset after it.
# shellcheck disable=SC2016  # the ${...} below is Nix interpolation, not shell
EVAL=$(REPO="$REPO" nix eval --impure --raw --expr '
  let
    cfg = (builtins.getFlake (builtins.getEnv "REPO")).packages.${builtins.currentSystem}.nixosConfigurations.deploy-contabo.extendModules {
      modules = [ { paas.user.sshGate = true; } ];
    };
  in
  cfg.config.sops.placeholder.sshAllowlist + "\n" + cfg.config.sops.templates."sshgate.nft".content
' 2>"$TMP/eval.err") || EVAL=
PLACEHOLDER=${EVAL%%$'\n'*}
TEMPLATE=${EVAL#*$'\n'}
if [[ -z $PLACEHOLDER || -z $TEMPLATE ]]; then
  cat "$TMP/eval.err" >&2
  fail "nix eval of the gate template"
fi

DOCKER_HOST=${DOCKER_HOST:-tcp://127.0.0.1:2375}
export DOCKER_HOST
dk() { docker -H "$DOCKER_HOST" "$@"; }

NET=sshgate-test-$$
NODE=sshgate-node-$$
ALLOWED=sshgate-allowed-$$
OTHER=sshgate-other-$$

cleanup_docker() {
  dk rm -f "$NODE" "$ALLOWED" "$OTHER" >/dev/null 2>&1
  dk network rm "$NET" >/dev/null 2>&1
}
cleanup_all() {
  cleanup_docker
  rm -rf "$TMP"
}
trap cleanup_all EXIT

connect() { # container
  dk exec "$1" sh -c 'timeout 3 nc -w 2 10.213.77.10 22 </dev/null >/dev/null 2>&1'
}

docker_tests() {
  local ready=0 _ rules

  # Only "no daemon" is a skip (decided by the caller). A daemon that cannot
  # run the test is a FAIL: a green run must mean the gate was exercised.
  if ! dk network create --subnet 10.213.77.0/24 "$NET" >/dev/null 2>&1; then
    fail "docker: cannot create the test network"
    return 0
  fi
  if ! dk run -d --name "$NODE" --network "$NET" --ip 10.213.77.10 \
    --cap-add NET_ADMIN alpine:3.20 \
    sh -c 'apk add --no-cache nftables >/dev/null 2>&1 && while true; do nc -l -p 22 >/dev/null 2>&1; done' \
    >/dev/null 2>&1; then
    fail "docker: node container failed (image pull or network)"
    return 0
  fi
  for _ in $(seq 1 90); do
    if dk exec "$NODE" sh -c 'netstat -ltn 2>/dev/null | grep -q ":22"'; then
      ready=1
      break
    fi
    sleep 0.5
  done
  if ((ready == 0)); then
    fail "docker: node never started its listener (apk install or NET_ADMIN)"
    return 0
  fi

  dk run -d --name "$ALLOWED" --network "$NET" --ip 10.213.77.11 alpine:3.20 sleep 3600 >/dev/null 2>&1
  dk run -d --name "$OTHER" --network "$NET" --ip 10.213.77.12 alpine:3.20 sleep 3600 >/dev/null 2>&1
  for _ in $(seq 1 20); do
    dk exec "$ALLOWED" true >/dev/null 2>&1 && dk exec "$OTHER" true >/dev/null 2>&1 && break
    sleep 0.5
  done

  # apply <allowlist-value>: render the ruleset for the container NIC and load
  # it the way the activation script does (`nft -f`, destroy the table when nft
  # rejects the file)
  apply() { # allowlist-value
    rules=${TEMPLATE//"$PLACEHOLDER"/"$1"}
    printf '%s\n' "${rules//ens18/eth0}" >"$TMP/rules.nft"
    dk cp "$TMP/rules.nft" "$NODE:/rules.nft" >/dev/null 2>&1
    dk exec "$NODE" sh -c 'nft -f /rules.nft >/dev/null 2>&1 || nft destroy table inet sshgate'
  }
  table_gone() { ! dk exec "$NODE" nft list table inet sshgate >/dev/null 2>&1; }

  if connect "$OTHER"; then pass "docker: other connects before the gate"; else fail "docker: other connects before the gate"; fi

  apply '10.213.77.11'

  # Every check below needs a gate that loaded: without it "blocked" and
  # "removes the gate" would pass while nothing was ever applied.
  if dk exec "$NODE" nft list table inet sshgate 2>/dev/null | grep -q '10.213.77.11'; then
    pass "docker: gate table applied"
  else
    fail "docker: gate table applied"
    return 0
  fi

  if connect "$ALLOWED"; then pass "docker: allowed client connects"; else fail "docker: allowed client connects"; fi
  if connect "$OTHER"; then fail "docker: other client is blocked"; else pass "docker: other client is blocked"; fi

  # Overlapping entries (a CIDR, an address inside it, and a duplicate) must
  # merge instead of making nft reject the ruleset.
  apply '10.213.77.0/24, 10.213.77.11, 10.213.77.11'
  if dk exec "$NODE" nft list set inet sshgate allowed 2>/dev/null | grep -q '10.213.77.0/24'; then
    pass "docker: overlapping allowlist merges and applies"
  else
    fail "docker: overlapping allowlist merges and applies"
  fi
  if connect "$OTHER"; then pass "docker: address inside the merged CIDR connects"; else fail "docker: address inside the merged CIDR connects"; fi

  # A live gate again, so that the next checks start from a blocked client.
  apply '10.213.77.11'

  # nft rejects the whole file for a bad entry: the activation then destroys
  # the table and port 22 is open to every source again.
  apply '10.213.77.11, not-an-ip'
  if table_gone; then pass "docker: invalid list removes the gate"; else fail "docker: invalid list removes the gate"; fi
  if connect "$OTHER"; then pass "docker: other connects after an invalid list"; else fail "docker: other connects after an invalid list"; fi

  # One address per line is not an nft set: rejected like an invalid entry.
  apply $'10.213.77.11\n10.213.77.12'
  if table_gone; then pass "docker: one-per-line list is rejected"; else fail "docker: one-per-line list is rejected"; fi

  # An empty allowlist must never load an empty set: that would drop every source.
  apply ''
  if table_gone; then pass "docker: empty list leaves the gate off"; else fail "docker: empty list leaves the gate off"; fi

  apply '10.213.77.11'
  dk exec "$NODE" nft destroy table inet sshgate >/dev/null 2>&1
  if table_gone; then
    pass "docker: clear removes the table"
  else
    fail "docker: clear removes the table"
  fi
  if connect "$OTHER"; then pass "docker: other connects after clear"; else fail "docker: other connects after clear"; fi
}

if ! dk version >/dev/null 2>&1; then
  echo "SKIP docker (no daemon at $DOCKER_HOST)"
else
  docker_tests
fi

if ((FAILS > 0)); then
  printf '\n%d test(s) FAILED\n' "$FAILS"
  exit 1
fi
printf '\nall ssh-gate tests passed\n'
