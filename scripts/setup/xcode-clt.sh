#!/bin/bash
# Install the Xcode Command Line Tools if they are not available yet.
set -euo pipefail

developer_dir="$(xcode-select -p 2>/dev/null || true)"
if [ -n "$developer_dir" ] && [ -x "$developer_dir/usr/bin/git" ]; then
  echo "Command Line Tools are already available at $developer_dir"
  exit 0
fi

xcode-select --install
echo "Finish the Command Line Tools installation, then rerun this script."
