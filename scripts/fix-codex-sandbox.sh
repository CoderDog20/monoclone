#!/bin/bash
# Lets Codex's sandbox work on Ubuntu 24.04. Run on your server; asks for your password.
#
# Ubuntu blocks programs from creating private "user namespaces", which the sandbox tool bwrap needs.
# This adds one rule that allows it for /usr/bin/bwrap only. Trade-off: any program that runs bwrap
# gets that ability too. Undo:
#   sudo apparmor_parser -R /etc/apparmor.d/bwrap-userns && sudo rm /etc/apparmor.d/bwrap-userns
set -e
FILE=/etc/apparmor.d/bwrap-userns
[ ! -e "$FILE" ] || { echo "$FILE already exists. Nothing changed."; exit 1; }
sudo tee "$FILE" >/dev/null <<'RULE'
abi <abi/4.0>,
include <tunables/global>

profile bwrap-userns /usr/bin/bwrap flags=(unconfined) {
  userns,
}
RULE
sudo apparmor_parser -r "$FILE"
if bwrap --unshare-user --unshare-net --ro-bind / / true; then echo "Fixed: Codex's sandbox works now."
else echo "Still blocked. Undo with the two commands at the top of this script."; exit 1; fi
