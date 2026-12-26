#!/bin/bash
# Switch this Mac to the tip of a GitHub branch. Runs as root, started on
# demand by the launchd job in darwin/deploy; not meant to be run by hand.
#
# Usage: nix-deploy-run.sh <git> <owner/repo> <branch> <host>
#
# Every run replaces the log. scripts/deploy-darwin.sh reads its first and last
# lines, so keep their format:
#   nix-deploy: started <time> pid=<pid>
#   nix-deploy: finished exit=<status>
set -uo pipefail

if [ "$#" -ne 4 ]; then
  echo "usage: $0 <git> <owner/repo> <branch> <host>" >&2
  exit 2
fi

git=$1
repo=$2
branch=$3
host=$4
rebuild=${NIX_DEPLOY_REBUILD:-/run/current-system/sw/bin/darwin-rebuild}

exec >"${NIX_DEPLOY_LOG:-/var/log/nix-deploy.log}" 2>&1 </dev/null
status=1
trap 'echo "nix-deploy: finished exit=$status"' EXIT
echo "nix-deploy: started $(date -u +%Y-%m-%dT%H:%M:%SZ) pid=$$"

# Without Full Disk Access the activation would fail half way, at the first app
# bundle it may not modify. Only programs with that access can read this file.
if ! head -c 1 "${NIX_DEPLOY_FDA_PROBE:-/Library/Application Support/com.apple.TCC/TCC.db}" >/dev/null; then
  echo "nix-deploy: no Full Disk Access. On this Mac's screen, open System Settings >"
  echo "nix-deploy: Privacy & Security > Full Disk Access and add ${NIX_DEPLOY_LAUNCHER:-the launcher}"
  exit 1
fi

# Resolve the branch once, so the log names the exact revision and Nix cannot
# reuse a cached, older tip.
revision=$(GIT_TERMINAL_PROMPT=0 "$git" ls-remote --exit-code \
  "https://github.com/$repo.git" "refs/heads/$branch" | cut -f1)
if ! [[ $revision =~ ^[0-9a-f]{40}$ ]]; then
  echo "nix-deploy: could not resolve $branch of $repo"
  exit 1
fi

echo "nix-deploy: switching $host to $repo@$revision"
"$rebuild" switch --flake "github:$repo/$revision#$host"
status=$?
if [ "$status" -eq 0 ]; then
  # scripts/deploy-darwin.sh lists what is new since this revision.
  echo "$revision" >"${NIX_DEPLOY_REVISION:-/var/db/net.toqoz.nix-deploy.revision}"
fi
exit "$status"
