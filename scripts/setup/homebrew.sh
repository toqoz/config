#!/bin/bash
# Install Homebrew into /opt/homebrew if it is missing.
set -euo pipefail

prefix="${HOMEBREW_PREFIX:-/opt/homebrew}"
if [ -x "$prefix/bin/brew" ]; then
  echo "Homebrew is already installed at $prefix"
else
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

"$prefix/bin/brew" --version
