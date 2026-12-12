#!/bin/bash
# Add paths to a Spotlight VolumeConfiguration.plist "Exclusions" array.
#
# Usage: spotlight-exclusions.sh <VolumeConfiguration.plist> <path>...
#
# Only appends missing paths; entries added in System Settings are kept.
# Exit status: 0 = plist changed, 3 = already up to date, other = error.
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "usage: $0 <VolumeConfiguration.plist> <path>..." >&2
  exit 2
fi

plist=$1
shift

# Fail early (e.g. without Full Disk Access) before touching anything.
/usr/bin/plutil -lint -s "$plist" >/dev/null

if ! /usr/bin/plutil -extract Exclusions raw -o - "$plist" >/dev/null 2>&1; then
  /usr/bin/plutil -insert Exclusions -array "$plist"
fi

current=()
i=0
while value=$(/usr/bin/plutil -extract "Exclusions.$i" raw -o - "$plist" 2>/dev/null); do
  current+=("$value")
  i=$((i + 1))
done

changed=0
for path in "$@"; do
  found=0
  for existing in ${current[@]+"${current[@]}"}; do
    if [ "$existing" = "$path" ]; then
      found=1
      break
    fi
  done
  if [ "$found" -eq 0 ]; then
    /usr/bin/plutil -insert Exclusions -string "$path" -append "$plist"
    current+=("$path")
    changed=1
  fi
done

if [ "$changed" -eq 1 ]; then
  exit 0
fi
exit 3
