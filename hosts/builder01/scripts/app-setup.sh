#!/bin/bash
# Register builder01's GitHub App from remilis, then apply and check status.
set -euo pipefail

usage() {
  cat <<'USAGE'
usage: builder01-app-setup.sh SCOPE [SCALE_SET] [RUNNER_GROUP]

Run from the remilis checkout with the browser that approves the GitHub App.
SCOPE is OWNER/REPO for a repository or ORG for an organization.
USAGE
}

if [ $# -lt 1 ] || [ $# -gt 3 ]; then
  usage >&2
  exit 2
fi

scope=$1
scale_set=${2:-builder01-macos}
runner_group=${3:-}
host=${BUILDER01_HOST:-builder01}

setup_args=(ghalet app setup --scope "$scope" --scale-set "$scale_set" --listen 127.0.0.1:8765 --no-browser)
if [ -n "$runner_group" ]; then
  setup_args+=(--runner-group "$runner_group")
fi

ssh -t -L 8765:127.0.0.1:8765 "controller@$host" "${setup_args[@]}"
ssh "controller@$host" ghalet apply
ssh "controller@$host" ghalet status --fail-on-error
