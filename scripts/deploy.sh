#!/bin/bash
# Copies the server to your server, restarts it, and installs the phone app over Wi-Fi.
# Needs Tailscale (or home Wi-Fi) for the server, and the iPhone awake on the same Wi-Fi for the app.
set -e
cd "$(dirname "$0")/.."
. scripts/config.sh
SSH="ssh -i $KEY -o ConnectTimeout=10"
$SSH $PC true || { echo "Cannot reach your server. Nothing was changed."; exit 1; }
# A restart would cut off a reply that is being written.
busy=$($SSH $PC 'grep -l "\"working\": true" ~/.monoclone-server/sessions/*.json 2>/dev/null | wc -l')
[ "$busy" = 0 ] || [ "$1" = --force ] || { echo "$busy chat(s) look busy. Run again with --force to restart anyway."; exit 1; }
modules=(server/*.py scripts/away_watch.py scripts/price_refresh.py)
python3 -c 'import ast, pathlib, sys
for path in sys.argv[1:]:
    ast.parse(pathlib.Path(path).read_bytes(), filename=path)' "${modules[@]}"
python3 server/test_server.py
python3 -m unittest discover -s server -p test_jev.py
python3 -m unittest discover -s server -p test_codex_cache.py
python3 -m unittest discover -s server -p test_ask.py
python3 -m unittest discover -s server -p test_connectors.py
python3 -m unittest discover -s server -p test_prompt_policy.py
python3 -m unittest discover -s server -p test_usage_history.py
python3 server/test_chat_search.py
python3 -m unittest discover -s server -p test_orchestrator.py
python3 -m unittest discover -s server -p test_subscription_continuation.py
python3 -m unittest discover -s server -p test_projects.py
python3 -m unittest discover -s server -p test_image_delivery.py
python3 -m unittest discover -s server -p test_model_behavior.py
python3 -m unittest discover -s server -p test_prompt_delivery.py
python3 -m unittest discover -s server -p test_sync_offline.py
python3 -m unittest discover -s server -p test_away_password.py
node server/test_command_groups.js
node server/test_sync.js
pw=/tmp/pw3/bin/python
if [ -x "$pw" ]; then
    "$pw" server/test_projects_browser.py
    "$pw" server/test_projects_desktop_browser.py
    "$pw" server/test_parity_browser.py
    # Expose the bundled Node driver as playwright without installing packages.
    "$pw" - <<'PW_NODE'
import os, pathlib, playwright, subprocess, tempfile
with tempfile.TemporaryDirectory() as modules:
    package = pathlib.Path(playwright.__file__).parent / "driver" / "package"
    pathlib.Path(modules, "playwright").symlink_to(package, target_is_directory=True)
    subprocess.run(["node", "server/test_prompt_delivery_browser.cjs"],
                   env=dict(os.environ, NODE_PATH=modules), check=True)
PW_NODE
else
    echo "Warning: $pw unavailable. Skipping headless Chrome tests." >&2
fi
$SSH $PC 'cp ~/monoclone-server/server.py ~/monoclone-server/server.py.previous; rm -rf ~/monoclone-server/web.previous; cp -r ~/monoclone-server/web ~/monoclone-server/web.previous'
scp -q -i $KEY VERSION "${modules[@]}" scripts/monoclone-away.sh scripts/fix-codex-sandbox.sh scripts/set-away-password.sh $PC:monoclone-server/
scp -qr -i $KEY server/web $PC:monoclone-server/
$SSH $PC 'systemctl --user restart monoclone; sleep 4; systemctl --user is-active monoclone'
echo "Server updated."
./ios/install.sh || echo "Server is updated, but the phone app was not installed. Wake the iPhone and run ios/install.sh."
