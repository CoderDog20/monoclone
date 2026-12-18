#!/bin/bash
# Runs on your server every 2 minutes (monoclone-update.timer). Installs the staged server once nothing is using it.
STAGED=$HOME/monoclone-server-staged
LIVE=$HOME/monoclone-server
LOG=$HOME/.monoclone-server/update.log
[ -f "$STAGED/READY" ] || exit 0

wait_for() {  # note why, but only when the reason changes
  [ "$(tail -1 "$LOG" 2>/dev/null | cut -d' ' -f3-)" = "waiting: $1" ] || echo "$(date '+%F %T') waiting: $1" >>"$LOG"
  exit 0
}

grep -q '"working": true' "$HOME"/.monoclone-server/sessions/*.json 2>/dev/null && wait_for "a chat is still writing"

# Anything a chat started lives inside the service, and a restart would kill it.
group=$(systemctl --user show monoclone -p ControlGroup --value)
main_pid=$(systemctl --user show monoclone -p MainPID --value)
for pid in $(cat "/sys/fs/cgroup$group/cgroup.procs" 2>/dev/null); do
  [ "$pid" = "$main_pid" ] && continue
  command=$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null)
  case "$command" in
    "") ;;
    *) wait_for "still running: ${command:0:100}" ;;
  esac
done

BACKUP=$HOME/monoclone-server-backup-$(date +%Y%m%d-%H%M%S)
mkdir -p "$BACKUP" && cp -r "$LIVE"/*.py "$LIVE"/web "$BACKUP"/ || exit 1
rm "$STAGED/READY"
cp -r "$STAGED"/. "$LIVE"/
systemctl --user restart monoclone
sleep 5
if curl -fsS --max-time 10 http://127.0.0.1:8787/api/ping >/dev/null; then
  echo "$(date '+%F %T') updated (previous version in $BACKUP)" >>"$LOG"
else
  cp -r "$BACKUP"/. "$LIVE"/
  systemctl --user restart monoclone
  echo "$(date '+%F %T') FAILED to start, put the previous version back" >>"$LOG"
fi
