#!/bin/bash
# Installs the iPhone app the next time the phone is reachable (cable or same Wi-Fi), then removes itself.
# Set up by running:  scripts/install-phone-when-seen.sh queue
LABEL=app.monoclone.phone-once
PLIST=$HOME/Library/LaunchAgents/$LABEL.plist
REPO=$(cd "$(dirname "$0")/.." && pwd)
LOG=$HOME/.local/state/monoclone-phone-once.log

if [ "$1" = queue ]; then
  mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
  cat >"$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>$REPO/scripts/install-phone-when-seen.sh</string></array>
<key>StartInterval</key><integer>60</integer>
<key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$PLIST" && echo "Queued: checks every minute."
  exit
fi

if "$REPO/ios/install.sh" >"$LOG" 2>&1; then
  osascript -e 'display notification "The new app is on your iPhone." with title "MonoClone"' >/dev/null 2>&1
  rm -f "$PLIST"
  launchctl bootout "gui/$(id -u)/$LABEL"
fi
