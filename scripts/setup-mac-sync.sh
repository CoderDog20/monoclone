#!/bin/bash
# Gives the Mac app the server access token directly (Keychain), so nothing has to be pasted.
# The token travels over ssh and stdin only; it is never printed or put on a command line.
set -e
. "$(dirname "$0")/config.sh"
TOKEN=$(ssh -i "$KEY" -o BatchMode=yes "$PC" 'cat ~/.monoclone-server/token' | tr -d '\n')
[ -n "$TOKEN" ] || { echo "Could not read the token from your server."; exit 1; }
security delete-generic-password -s "$MONOCLONE_APP_ID" -a sync-token >/dev/null 2>&1 || true
printf "add-generic-password -s $MONOCLONE_APP_ID -a sync-token -A -w %s\n" "$TOKEN" | security -i >/dev/null
defaults write "$MONOCLONE_APP_ID" sync.url -string "$SERVER_URL"
unset TOKEN
echo "Saved. Quit MonoClone with Cmd+Q and open it again (use the Desktop launcher). It syncs a few seconds after it opens."
