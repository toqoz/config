#!/bin/bash
# Check that a builder01 runner job cannot reach privileged things.
set -euo pipefail

failures=0

check_denied() {
  description=$1
  shift
  if sudo -iu runner "$@" >/dev/null 2>&1; then
    echo "error: runner could: $description" >&2
    failures=1
  else
    echo "ok: runner cannot: $description"
  fi
}

check_denied "ssh as deploy" ssh -o ConnectTimeout=5 -o BatchMode=yes deploy@builder01 true
check_denied "reach ras01" curl -fsS -m 5 http://ras01:7070/health
check_denied "use sudo" sudo -n true
check_denied "read ghalet credentials" ls /Users/controller/.local/state/ghalet/credentials
exit "$failures"
