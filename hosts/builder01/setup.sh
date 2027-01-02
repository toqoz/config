#!/bin/bash
# Prepare builder01 before and after its first switch.
set -euo pipefail

usage() {
  cat <<'USAGE'
usage: hosts/builder01/setup.sh <command> [args]

  accounts              create controller, runner, and deploy accounts, hide
                        runner/deploy, and give controller a FileVault token
  tailscale             join the tailnet with tag:builder and Tailscale SSH
  app-setup SCOPE [SCALE_SET] [RUNNER_GROUP]
                        register the GitHub App from remilis, then apply and check status
  verify                check that a runner job cannot reach privileged things
USAGE
}

step() { printf '==> %s\n' "$*" >&2; }

user_exists() {
  id -u "$1" >/dev/null 2>&1
}

create_user() {
  user=$1
  shift
  if user_exists "$user"; then
    step "$user already exists"
    return
  fi
  step "creating $user"
  sudo sysadminctl -addUser "$user" "$@"
}

hide_user() {
  user=$1
  if sudo dscl . -read "/Users/$user" IsHidden >/dev/null 2>&1; then
    return
  fi
  sudo dscl . -create "/Users/$user" IsHidden 1
}

has_secure_token() {
  sudo fdesetup list | awk -F, '$1 == "controller" { found = 1 } END { exit !found }'
}

accounts() {
  create_user controller -fullName "GitHub Actions controller" -password - -adminUser steward -adminPassword -
  create_user runner -fullName "GitHub Actions runner" -password -
  create_user deploy -fullName "Nix deploy" -home /var/empty -shell /bin/sh -password -

  hide_user runner
  hide_user deploy

  if has_secure_token; then
    step "controller already has a FileVault secure token"
  else
    step "granting controller a FileVault secure token"
    sudo sysadminctl -secureTokenOn controller -password - -adminUser steward -adminPassword -
  fi
}

join_tailscale() {
  sudo tailscale up --ssh --operator=steward --advertise-tags=tag:builder
}

app_setup() {
  scope=${1:?usage: hosts/builder01/setup.sh app-setup SCOPE [SCALE_SET] [RUNNER_GROUP]}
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
}

verify() {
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
}

command=${1:-}
if [ $# -gt 0 ]; then
  shift
fi
case "$command" in
  accounts) accounts "$@" ;;
  tailscale) join_tailscale "$@" ;;
  app-setup) app_setup "$@" ;;
  verify) verify "$@" ;;
  -h | --help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
