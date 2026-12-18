#!/bin/bash
# Runs on your server. Turns the Cloudflare tunnel to MonoClone's local-models-only port on or off.
#   monoclone-away.sh on | off | link
# "on" also starts a timer (away_watch.py) that restarts a broken tunnel and emails a changed address.
# User-level only (no sudo). The tunnel is a free "quick tunnel": its address changes whenever it restarts.
set -e
UNIT=~/.config/systemd/user/monoclone-tunnel.service
WATCH=~/.config/systemd/user/monoclone-away-watch
DIR=$(cd "$(dirname "$0")" && pwd)
address() { curl -s --max-time 3 http://127.0.0.1:8789/quicktunnel | python3 -c 'import json,sys; print(json.load(sys.stdin).get("hostname",""))' 2>/dev/null || true; }
link() {
  host=$(address)
  [ -n "$host" ] || { echo "The tunnel is not running."; return 1; }
  # The token sits after the # so it is never sent in the address itself.
  echo "https://$host/#t=$(cat ~/.monoclone-server/away-token)"
}
case "${1:-link}" in
on)
  BIN=$(command -v cloudflared || echo ~/.local/bin/cloudflared)
  [ -x "$BIN" ] || { echo "cloudflared is not installed."; exit 1; }
  curl -s --max-time 3 http://127.0.0.1:8788/api/ping >/dev/null || { echo "The MonoClone server is not answering on port 8788. Update it first."; exit 1; }
  mkdir -p ~/.config/systemd/user
  cat > "$UNIT" <<EOF
[Unit]
Description=Cloudflare tunnel to MonoClone (local models only)
After=network-online.target monoclone.service

[Service]
ExecStart=$BIN tunnel --config /dev/null --no-autoupdate --url http://127.0.0.1:8788 --metrics 127.0.0.1:8789
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
EOF
  cat > "$WATCH.service" <<EOF
[Unit]
Description=Check the MonoClone tunnel and email a changed address

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 $DIR/away_watch.py
TimeoutStartSec=150
EOF
  cat > "$WATCH.timer" <<EOF
[Unit]
Description=Check the MonoClone tunnel every 3 minutes

[Timer]
OnActiveSec=1min
OnUnitActiveSec=3min
AccuracySec=15s

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  # enable --now leaves a running tunnel alone, so its address stays the same.
  systemctl --user enable --now monoclone-tunnel >/dev/null 2>&1
  systemctl --user enable --now monoclone-away-watch.timer >/dev/null 2>&1
  for _ in $(seq 30); do [ -n "$(address)" ] && break; sleep 1; done
  link ;;
off)
  # The watcher goes first so it cannot bring the tunnel back.
  systemctl --user disable --now monoclone-away-watch.timer 2>/dev/null || true
  systemctl --user stop monoclone-away-watch.service 2>/dev/null || true
  systemctl --user disable --now monoclone-tunnel
  echo "Tunnel is off." ;;
link) link ;;
*) echo "Use: monoclone-away.sh on | off | link"; exit 1 ;;
esac
