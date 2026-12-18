#!/bin/bash
# Sends the server to your server now and installs it there by itself as soon as nothing is using it.
# Unlike deploy.sh this never interrupts a chat or a program a chat started.
set -e
cd "$(dirname "$0")/.."
. scripts/config.sh
# Reuse ONE connection (same socket name as ~/.ssh/config): every new login made the PC's desktop restart itself.
OPTS="-i $KEY -o ConnectTimeout=10 -o BatchMode=yes -o ControlMaster=auto -o ControlPath=$HOME/.ssh/cm/%r@%h-%p -o ControlPersist=4h -o ServerAliveInterval=20"
SSH="ssh $OPTS"
$SSH $PC true || { echo "Cannot reach your server. Nothing was changed."; exit 1; }
python3 server/test_server.py
python3 -m unittest discover -s server -p test_jev.py
python3 -m unittest discover -s server -p test_codex_cache.py
python3 -m unittest discover -s server -p test_ask.py
python3 -m unittest discover -s server -p test_prompt_policy.py
python3 -m unittest discover -s server -p test_projects.py
python3 -m unittest discover -s server -p test_usage_history.py
python3 server/test_chat_search.py
python3 -m unittest discover -s server -p test_subscription_continuation.py
python3 -m unittest discover -s server -p test_model_behavior.py
node server/test_command_groups.js

# Hold the timer off while files are being copied.
$SSH $PC 'rm -f ~/monoclone-server-staged/READY; mkdir -p ~/monoclone-server-staged ~/.config/systemd/user ~/.local/bin'
scp -q -i $KEY VERSION server/server.py server/connectors.py server/orchestrator.py server/session_sync.py server/images.py server/desktop.py server/away.py server/localimage.py server/public_web.py server/extras.py server/jev.py server/prompt_policy.py server/usage_history.py server/chat_search.py scripts/monoclone-away.sh scripts/away_watch.py scripts/fix-codex-sandbox.sh $PC:monoclone-server-staged/
scp -qr -i $KEY server/web $PC:monoclone-server-staged/
scp -q -i $KEY scripts/apply-update.sh $PC:.local/bin/monoclone-apply-update.sh
$SSH $PC 'cat > ~/.config/systemd/user/monoclone-update.service <<UNIT
[Unit]
Description=Install a queued MonoClone server update
[Service]
Type=oneshot
ExecStart=/bin/bash %h/.local/bin/monoclone-apply-update.sh
UNIT
cat > ~/.config/systemd/user/monoclone-update.timer <<UNIT
[Unit]
Description=Check for a queued MonoClone server update
[Timer]
OnBootSec=1min
OnActiveSec=10s
OnUnitInactiveSec=2min
[Install]
WantedBy=timers.target
UNIT
systemctl --user daemon-reload
touch ~/monoclone-server-staged/READY
systemctl --user enable --now monoclone-update.timer 2>&1
systemctl --user restart monoclone-update.timer'
echo "Queued. See ~/.monoclone-server/update.log on your server."
