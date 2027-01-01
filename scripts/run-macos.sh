#!/bin/zsh
set -eu
ROOT="${0:A:h:h}"
NODE="$(command -v node)"
APP="$ROOT/build/Build/Products/Debug/OrbitKVM.app"
if [[ ! -d "$APP" || ! -d "$ROOT/BrowserHelper/node_modules/cloakbrowser" ]]; then
  print -u2 'Build the app and run npm ci --prefix BrowserHelper --ignore-scripts first. See docs/CLOUD_DEVELOPMENT.md.'
  exit 1
fi
# Store executable locations only, never login credentials.
defaults write coops.jetkvm cloudBrowserNodePath -string "$NODE"
defaults write coops.jetkvm cloudBrowserHelperDirectory -string "$ROOT/BrowserHelper"
open "$APP"
