#!/usr/bin/env python3
"""Runs on your server every few minutes (monoclone-away-watch.timer, set up by monoclone-away.sh on).

Restarts the tunnel when it stays broken, and emails the new address when it changes.
Mail settings come from the environment (MONOCLONE_AWAY_MAIL_TO, MONOCLONE_MAIL_DIR holding mail.json and mail-app-password,
optional MONOCLONE_SMTP_HOST). They are read only when sending. The access token is never mailed."""
import json, os, re, smtplib, subprocess, sys, time, urllib.request
from email.message import EmailMessage

TO = os.environ.get("MONOCLONE_AWAY_MAIL_TO", "")  # the only recipient, on purpose
MAIL_DIR = os.path.expanduser(os.environ.get("MONOCLONE_MAIL_DIR", "~/.config/monoclone/mail"))
SMTP_HOST = os.environ.get("MONOCLONE_SMTP_HOST", "smtp.gmail.com")
STATE = os.path.expanduser("~/.monoclone-server/away-watch.json")
METRICS = "http://127.0.0.1:8789/quicktunnel"
LOCAL = "http://127.0.0.1:8788/api/ping"
INTERNET = ("https://www.google.com/generate_204", "https://www.cloudflare.com/cdn-cgi/trace")
FAILS = 3
GAP, PER_DAY = 600, 10

def fetch(url):
    """The body, or None if the address does not answer properly."""
    try:
        with urllib.request.urlopen(url, timeout=15) as r: return r.read(4096)
    except Exception: return None

def ping(url):
    try: return json.loads(fetch(url))["ok"] is True
    except Exception: return False

def hostname():
    try: host = json.loads(fetch(METRICS))["hostname"]
    except Exception: return ""
    return host if re.fullmatch(r"[a-z0-9-]+\.trycloudflare\.com", str(host)) else ""

def enabled(): return subprocess.run(["systemctl", "--user", "is-enabled", "--quiet", "monoclone-tunnel"]).returncode == 0

def restart(unit): subprocess.run(["systemctl", "--user", "restart", unit], check=True, timeout=60)

def send(address):
    if not TO: raise RuntimeError("MONOCLONE_AWAY_MAIL_TO is not set")
    with open(os.path.join(MAIL_DIR, "mail.json")) as f: sender = json.load(f)["address"]
    msg = EmailMessage()
    msg["From"], msg["To"], msg["Subject"] = sender, TO, "MonoClone away address"
    msg.set_content(
        "MonoClone's away address is now:\n\n%s\n\n"
        "1. On the Mac: open MonoClone, Settings, Sync. Paste the address into \"Away address\" and press Use.\n"
        "2. In a browser: open the address and paste the away token you saved earlier "
        "(the part after #t= in your saved link).\n\n"
        "If the address changes again, you will get another email.\n" % address)
    done = False
    try:
        with smtplib.SMTP_SSL(SMTP_HOST, 465, timeout=30) as s:
            with open(os.path.join(MAIL_DIR, "mail-app-password")) as f: s.login(sender, f.read().strip())
            s.send_message(msg)
            done = True
    except Exception:
        if not done: raise  # an error while hanging up must not cause a second copy

def load():
    try:
        with open(STATE) as f: return json.load(f)
    except (OSError, ValueError): return {}

def save(state):
    with open(STATE + ".tmp", "w") as f: json.dump(state, f)
    os.replace(STATE + ".tmp", STATE)

def run():
    if not enabled(): return
    state, host = load(), hostname()
    if not (host and ping("https://%s/api/ping" % host)):
        if not any(fetch(u) is not None for u in INTERNET):
            state["fails"] = 0  # a restart would change the address for nothing
            save(state); return print("The internet is unreachable. Leaving the tunnel alone.")
        state["fails"] = state.get("fails", 0) + 1
        print("Tunnel check failed (%d of %d)." % (state["fails"], FAILS))
        if state["fails"] >= FAILS and enabled():  # asked again: it may have just been turned off
            state["fails"] = 0
            if not ping(LOCAL): print("Restarting monoclone."); restart("monoclone")
            print("Restarting monoclone-tunnel."); restart("monoclone-tunnel")
        return save(state)
    state["fails"] = 0
    save(state)
    address, now = "https://" + host, time.time()
    if address == state.get("sent"): return
    recent = [t for t in state.get("times", []) if now - t < 86400]
    if len(recent) >= PER_DAY or (recent and now - recent[-1] < GAP):
        return print("New address, but the email limit is reached. Will try again later.")
    try: send(address)
    except Exception as e:  # only the kind of error: nothing from the login goes to the log
        print("Email failed (%s %s). Will try again." % (type(e).__name__, getattr(e, "smtp_code", "")))
        sys.exit(1)
    state["sent"], state["times"] = address, recent + [now]
    save(state)
    print("Emailed the new address.")

if __name__ == "__main__": run()
