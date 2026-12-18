#!/bin/bash
# Builds MonoClone Phone, signs it with your Apple team and installs it on the connected iPhone.
# Plug the phone in, unlock it, and trust this Mac first. Run from this folder.
set -eo pipefail
cd "$(dirname "$0")"
# Your Apple developer team id comes from ~/.config/monoclone/server.env (MONOCLONE_APPLE_TEAM), never from the repository.
[ -f "$HOME/.config/monoclone/server.env" ] && . "$HOME/.config/monoclone/server.env"
TEAM_ARG=(); [ -n "${MONOCLONE_APPLE_TEAM:-}" ] && TEAM_ARG=(DEVELOPMENT_TEAM="$MONOCLONE_APPLE_TEAM")
# Optional: keep an existing install by reusing its bundle id.
[ -n "${MONOCLONE_PHONE_BUNDLE_ID:-}" ] && TEAM_ARG+=(PRODUCT_BUNDLE_IDENTIFIER="$MONOCLONE_PHONE_BUNDLE_ID")
DEVICE=$(xcrun devicectl list devices 2>/dev/null | grep -E 'physical' | grep -E 'connected|available' | grep -v 'unavailable' | grep -i iphone | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' | head -1 || true)
[ -n "$DEVICE" ] || { echo "No iPhone found. Plug it in and unlock it."; exit 1; }
xcodebuild -project MonoClonePhone.xcodeproj -scheme MonoClonePhone -destination 'generic/platform=iOS' -allowProvisioningUpdates -derivedDataPath build ${TEAM_ARG[@]+"${TEAM_ARG[@]}"} build | tail -1
xcrun devicectl device install app --device "$DEVICE" build/Build/Products/Debug-iphoneos/MonoClonePhone.app
echo "Installed. First time: Settings > General > VPN & Device Management > trust your developer profile."
