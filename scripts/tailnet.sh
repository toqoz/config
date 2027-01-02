#!/usr/bin/env bash
# Render tailnet/ with decrypted secrets and run taildef against it.
set -euo pipefail
umask 077

command=${1:?usage: tailnet.sh validate|plan|apply [flags...]}
shift

repo_root=$(git rev-parse --show-toplevel)
tailnet_dir="$repo_root/tailnet"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

sops -d --output-type json "$tailnet_dir/secrets.sops.json" > "$work/secrets.json"
python3 "$tailnet_dir/render.py" "$tailnet_dir" "$work" "$work/secrets.json"

needs_key=false
case "$command" in
  plan|apply) needs_key=true ;;
  validate)
    for arg in "$@"; do
      case "$arg" in
        -remote|--remote) needs_key=true ;;
      esac
    done
    ;;
esac

if [ "$needs_key" = true ] && [ -z "${TAILSCALE_API_KEY:-}" ]; then
  key_ref='op://99 - agents/taildef/credential'
  if [ -n "${OP_SERVICE_ACCOUNT_TOKEN:-}" ]; then
    TAILSCALE_API_KEY=$(op read "$key_ref")
  elif command -v security >/dev/null 2>&1 &&
    token=$(security find-generic-password -s 1password-cli -a service-account-token -w 2>/dev/null); then
    TAILSCALE_API_KEY=$(OP_SERVICE_ACCOUNT_TOKEN="$token" op read "$key_ref")
    unset token
  else
    TAILSCALE_API_KEY=$(op read "$key_ref")
  fi
  export TAILSCALE_API_KEY
fi

case "$command" in
  validate|plan|apply)
    taildef "$command" -f "$work/tailnet.yaml" "$@"
    ;;
  *)
    echo "unknown tailnet command: $command" >&2
    exit 2
    ;;
esac
