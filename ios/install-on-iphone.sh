#!/usr/bin/env bash
# Builds Dante Remote and installs it on a paired iPhone, by cable or over the home Wi-Fi, then opens it.
# The iPhone is DEVICE (a UDID) or else the first iPhone devicectl reports as connected.
# Each install also renews the 7 days a free Apple ID gives the app.
set -euo pipefail

cd "$(dirname "$0")"
derived="${DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/DanteRemote-cli}"
device="${DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && / connected |available \(paired\)/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) { print $i; exit } }')}"
if [[ -z "$device" ]]; then
  echo "No iPhone is connected: plug it in once, or put it on the same Wi-Fi as this Mac and unlock it." >&2
  exit 1
fi

xcodegen generate --quiet
xcodebuild -project DanteRemote.xcodeproj -scheme DanteRemote -destination "id=$device" \
  -derivedDataPath "$derived" -allowProvisioningUpdates -quiet build
xcrun devicectl device install app --device "$device" "$derived/Build/Products/Debug-iphoneos/DanteRemote.app" >/dev/null
xcrun devicectl device process launch --device "$device" com.4thedoctor.dante.remote >/dev/null
echo "Dante Remote installed and opened on $device."
