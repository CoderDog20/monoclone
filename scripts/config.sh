# Sourced by the other scripts. Reads your own server details from a file that is never committed:
#   ~/.config/monoclone/server.env   (copy .env.example there and fill it in)
# or from the same variables in the environment.
MONOCLONE_ENV_FILE="${MONOCLONE_ENV_FILE:-$HOME/.config/monoclone/server.env}"
[ -f "$MONOCLONE_ENV_FILE" ] && . "$MONOCLONE_ENV_FILE"
: "${MONOCLONE_SERVER_HOST:?Set MONOCLONE_SERVER_HOST in $MONOCLONE_ENV_FILE (see .env.example)}"
: "${MONOCLONE_SERVER_USER:?Set MONOCLONE_SERVER_USER in $MONOCLONE_ENV_FILE (see .env.example)}"
MONOCLONE_SERVER_PORT="${MONOCLONE_SERVER_PORT:-8787}"
MONOCLONE_SSH_KEY="${MONOCLONE_SSH_KEY:-$HOME/.ssh/id_ed25519}"
MONOCLONE_APP_ID="${MONOCLONE_APP_ID:-app.monoclone.MonoClone}"
KEY="$MONOCLONE_SSH_KEY"
PC="$MONOCLONE_SERVER_USER@$MONOCLONE_SERVER_HOST"
SERVER_URL="http://$MONOCLONE_SERVER_HOST:$MONOCLONE_SERVER_PORT"
