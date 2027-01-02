#!/bin/bash
# Create builder01's accounts, hide runner/deploy, and give controller a FileVault token.
set -euo pipefail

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
