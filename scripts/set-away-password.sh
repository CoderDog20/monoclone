#!/bin/bash
# Runs on your server as the normal user (no sudo). Sets, removes or reports the away password.
#   printf '%s' "$PASSWORD" | set-away-password.sh      (or type it, then Ctrl-D; it is read from stdin, never argv)
#   set-away-password.sh --off        removes the file: away chats go back to local models only
#   set-away-password.sh --status     prints "on" or "off"
set -e
BASE="${MONOCLONE_BASE:-$HOME/.monoclone-server}"
FILE="$BASE/away-password.hash"
case "$1" in
  --status) [ -s "$FILE" ] && echo on || echo off; exit 0 ;;
  --off) rm -f "$FILE"; echo off; exit 0 ;;
  "") ;;
  *) echo "usage: set-away-password.sh [--off|--status]  (password on stdin)" >&2; exit 2 ;;
esac
mkdir -p "$BASE"; chmod 700 "$BASE"
[ -t 0 ] && { printf 'Away password (hidden): ' >&2; stty -echo; }
SERVER_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -f "$SERVER_DIR/away.py" ] || SERVER_DIR="$SERVER_DIR/../server"
PY=$(cat <<'PY'
import os, sys
sys.path.insert(0, sys.argv[1])
import away
password = sys.stdin.readline().rstrip("\r\n")
if len(password) < 10 or len(password) > away.MAX_PASSWORD: sys.exit("Use 10 to 256 characters.")
path = os.environ["MONOCLONE_FILE"]
fd = os.open(path + ".tmp", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f: f.write(away.make_hash(password))
os.replace(path + ".tmp", path); os.chmod(path, 0o600)
PY
)
MONOCLONE_FILE="$FILE" python3 -c "$PY" "$SERVER_DIR"
[ -t 0 ] && { stty echo; echo >&2; }
echo on
