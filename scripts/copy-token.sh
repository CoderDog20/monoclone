#!/bin/bash
# Copies the MonoClone server access token from your server to this Mac's clipboard without printing it.
# Paste it into the phone app or Settings > Data > Sync, then copy something else to clear it.
set -e
. "$(dirname "$0")/config.sh"
ssh -i "$KEY" -o BatchMode=yes "$PC" 'cat ~/.monoclone-server/token' | tr -d '\n' | pbcopy
echo "Token copied to the clipboard."
