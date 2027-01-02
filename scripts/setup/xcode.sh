#!/bin/bash
# Open Xcode in the App Store if needed, then finish its command-line setup.
set -euo pipefail

xcode_app="${XCODE_APP:-/Applications/Xcode.app}"
if [ ! -d "$xcode_app" ]; then
  open "macappstores://itunes.apple.com/app/id497799835"
  echo "Install Xcode from the App Store, open it once, then rerun this script."
  exit 0
fi

sudo xcode-select -s "$xcode_app/Contents/Developer"
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS
