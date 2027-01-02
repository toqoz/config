#!/bin/bash
# Open Full Disk Access settings and reveal the nix-deploy launcher in Finder,
# so it can be added to the list. The grant itself cannot be made from a command.
set -euo pipefail

launcher=${NIX_DEPLOY_LAUNCHER:-/Library/PrivilegedHelperTools/net.toqoz.nix-deploy.app}

if [ ! -e "$launcher" ]; then
  echo "error: $launcher is not installed; run switch-<host> first" >&2
  exit 1
fi

open -R "$launcher"
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
echo "In System Settings > Privacy & Security > Full Disk Access, add $launcher."
