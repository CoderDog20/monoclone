#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
swift test
app_path="$HOME/Applications/MonoClone.app"
python3 scripts/package.py "$app_path"
open "$app_path"
print "Opened: $app_path"
