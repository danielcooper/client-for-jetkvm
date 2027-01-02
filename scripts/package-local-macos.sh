#!/bin/zsh
# Local installation package only: no Developer ID notarization or public distribution claim.
set -eu
ROOT="${0:A:h:h}"
APP="$ROOT/build/Build/Products/Release/OrbitKVM.app"
VERSION="${VERSION:-1.1.0}"
IDENTITY="${SIGN_IDENTITY:?Set SIGN_IDENTITY to a local code-signing identity}"
HELPER="$APP/Contents/Resources/BrowserHelper"
mkdir -p "$HELPER/runtime" "$ROOT/dist"
cp "$ROOT/BrowserHelper/login.mjs" "$ROOT/BrowserHelper/login-core.mjs" "$ROOT/BrowserHelper/package.json" "$ROOT/BrowserHelper/package-lock.json" "$HELPER/"
ditto "$ROOT/BrowserHelper/node_modules" "$HELPER/node_modules"
cp -L "$(command -v node)" "$HELPER/runtime/node"
cp "$HOME/.hermes/node/LICENSE" "$HELPER/runtime/NODE-LICENSE.txt"
cat > "$ROOT/dist/node-entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>
PLIST
codesign --force --options runtime --timestamp=none --entitlements "$ROOT/dist/node-entitlements.plist" --sign "$IDENTITY" "$HELPER/runtime/node"
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP/Contents/Frameworks/WebRTC.framework"
codesign --force --options runtime --timestamp=none --entitlements "$ROOT/JetKVM/JetKVM.entitlements" --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
"$HELPER/runtime/node" --input-type=module -e "import('$HELPER/node_modules/cloakbrowser/dist/index.js').then(()=>console.log('Bundled browser helper imports successfully'))"
STAGING="$(mktemp -d "$ROOT/dist/installer.XXXXXX")"
ditto "$APP" "$STAGING/OrbitKVM.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "OrbitKVM $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$ROOT/dist/OrbitKVM-$VERSION-macOS-arm64.dmg"
