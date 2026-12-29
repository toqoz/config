#!/usr/bin/env bash
# Start this Mac's on-demand deploy job and follow it to the end.
#
# Usage: deploy-local.sh <checkout>
#
# The job runs under launchd, so losing the terminal (or pressing Ctrl-C) does
# not stop it. Exits with the status of the switch. The kickstart needs sudo, so
# coding agents running as the same account cannot start it without Touch ID or
# the password.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 <checkout>" >&2
  exit 2
fi

checkout=$1
label=${DEPLOY_LABEL:?}
log=${DEPLOY_LOG:?}
revision=${DEPLOY_REVISION:?}
repo=${DEPLOY_REPO:?}
branch=${DEPLOY_BRANCH:?}
interval=${DEPLOY_INTERVAL:-3}
start_timeout=${DEPLOY_START_TIMEOUT:-60}
timeout=${DEPLOY_TIMEOUT:-3600}

# Show what this deploy adds, using the checkout this runs in. It is only
# information: the job resolves the branch itself.
list_changes() {
  local applied=$1
  if [ -z "$applied" ]; then
    echo "No earlier deploy is recorded on this Mac."
  elif ! git fetch --quiet "https://github.com/$repo.git" "$branch" 2>/dev/null ||
    ! git cat-file -e "$applied^{commit}" 2>/dev/null; then
    echo "Cannot list the changes since $applied from this directory."
  else
    echo "Changes since the last deploy:"
    git --no-pager log --oneline "$applied..FETCH_HEAD"
  fi
}

previous=$(head -n 1 "$log" 2>/dev/null || true)
applied=$(cat "$revision" 2>/dev/null || true)
list_changes "$applied"

# Some tool settings link into the checkout, and the job applies GitHub's main
# without touching it.
checkout_warning=
if ! git -C "$checkout" pull --ff-only; then
  checkout_warning="warning: could not update $checkout; settings linked into it stay as they are"
  echo "$checkout_warning" >&2
fi

# -k ignores a credential cached by an earlier sudo, so every deploy asks this
# account for Touch ID or its password instead of reusing one the agent-side
# commands could have used.
sudo -k /bin/launchctl kickstart "system/$label"

snapshot=$(mktemp)
trap 'rm -f "$snapshot"' EXIT

started=
printed=0
status=
SECONDS=0
while [ -z "$status" ]; do
  # A failed read is expected while the switch restarts tailscaled.
  if cat "$log" >"$snapshot" 2>/dev/null; then
    first=$(head -n 1 "$snapshot")
    if [ -z "$started" ] && [ "$first" != "$previous" ] && [[ $first == "nix-deploy: started "* ]]; then
      started=1
    fi
    if [ -n "$started" ]; then
      # Count newlines, so a line still being written waits for the next read.
      complete=$(($(wc -l <"$snapshot")))
      if [ "$complete" -gt "$printed" ]; then
        sed -n "$((printed + 1)),${complete}p" "$snapshot"
        printed=$complete
      fi
      last=$(sed -n "${complete}p" "$snapshot")
      if [[ $last =~ ^"nix-deploy: finished exit="([0-9]+)$ ]]; then
        status=${BASH_REMATCH[1]}
        break
      fi
    fi
  fi

  if [ -z "$started" ] && [ "$SECONDS" -ge "$start_timeout" ]; then
    echo "error: no new deploy started on this Mac; one may already be running. See $log." >&2
    exit 1
  fi
  if [ "$SECONDS" -ge "$timeout" ]; then
    echo "error: gave up waiting; the deploy may still be running. See $log." >&2
    exit 1
  fi
  sleep "$interval"
done

if [ -n "$checkout_warning" ]; then
  echo "$checkout_warning" >&2
fi
exit "$status"
