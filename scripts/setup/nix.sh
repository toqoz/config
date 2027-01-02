#!/bin/bash
# Install Nix with flakes enabled if it is missing.
set -euo pipefail

if command -v nix >/dev/null 2>&1; then
  echo "Nix is already installed: $(command -v nix)"
  exit 0
fi

curl -sSfL https://artifacts.nixos.org/nix-installer | sh -s -- install --enable-flakes
echo
echo "Open a new terminal, or load the installer environment with:"
echo "  . /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh"
