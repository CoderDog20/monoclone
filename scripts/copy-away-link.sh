#!/bin/bash
# Run on the Mac while at home: puts the full away link (address and token) on the clipboard without showing it.
# Save it in your Passwords app so a browser away from home can sign in.
. "$(dirname "$0")/config.sh"
link=$(ssh -i "$KEY" -o BatchMode=yes "$PC" '~/monoclone-server/monoclone-away.sh link') || { echo "Could not get the link."; exit 1; }
printf '%s' "$link" | pbcopy
echo "Away link copied. Keep it private."
