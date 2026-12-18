"""Cloudflare access: local-model execution and authenticated transcript/picture sync.

It listens on its own localhost port with its own token, so the main token and the main routes (Claude, Codex,
files, terminal, project editing) are never on the public internet. `S` is the running server module."""
import session_sync
import base64, hashlib, hmac, json, os, re, secrets, sys, threading, time

PORT = int(os.environ.get("MONOCLONE_AWAY_PORT", "8788"))
METRICS = os.environ.get("MONOCLONE_TUNNEL_METRICS", "127.0.0.1:8789")
PAGES = {"/", "/index.html", "/app.js", "/style.css", "/icon.svg", "/monoclone-icon.png", "/manifest.webmanifest", "/usage_history.js", "/picture_viewer.css", "/picture_viewer.js", "/picture_upload.js", "/local_options.js", "/chat_history.js"}
OLLAMA_PATHS = {("GET", "/api/version"), ("GET", "/api/tags"), ("GET", "/api/ps"), ("POST", "/api/show"), ("POST", "/api/chat")}
SESSION_ID = re.compile(r"[0-9A-Za-z-]{8,64}")
MAX_BODY = 25 * 1024 * 1024

# --- Optional away password: Claude/Codex chats through the tunnel. Off unless <BASE>/away-password.hash exists. ---
HEADER = "X-MonoClone-Password"
HASH_FILE = "away-password.hash"
MAX_FAILS, LOCK_SECONDS, FAIL_DELAY, MAX_PASSWORD = 5, 15 * 60, 0.5, 256
ITERATIONS = 600000
NEEDS_PASSWORD = {("POST", "/api/steer"), ("POST", "/api/steer/cancel"), ("POST", "/api/workers/stop"), ("POST", "/api/desktop/approve")}
ALLOWED = NEEDS_PASSWORD | {("POST", "/api/chat"), ("POST", "/api/stop")}
JOB_STREAM = re.compile(r"/api/jobs/[0-9A-Za-z-]+/stream")
SESSION_GET = re.compile(r"/api/sessions/[0-9A-Za-z-]+")
_tries, _tries_lock = {}, threading.Lock()  # ip -> [failures, locked_until]
_proof_key, _proofs = secrets.token_bytes(32), {}  # short memory of passwords that just verified (the hash is slow; chats poll)

def make_hash(password):
    """Self-describing salted slow hash: pbkdf2-sha256$iterations$salt$hash."""
    salt = secrets.token_bytes(16)
    h = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ITERATIONS, 32)
    b = lambda x: base64.b64encode(x).decode()
    return "pbkdf2-sha256$%d$%s$%s" % (ITERATIONS, b(salt), b(h))

def verify_hash(stored, password):
    try:
        kind, iterations, salt, want = stored.strip().split("$")
        iterations = int(iterations)
        if kind != "pbkdf2-sha256" or not 600000 <= iterations <= 20000000: return False
        salt, want = base64.b64decode(salt), base64.b64decode(want)
        return hmac.compare_digest(hashlib.pbkdf2_hmac("sha256", password.encode(), salt, iterations, len(want)), want)
    except (ValueError, TypeError): return False

def stored_hash(base):
    try:
        with open(os.path.join(base, HASH_FILE)) as f: return f.read().strip() or None
    except OSError: return None

def password_ok(stored, password):
    if len(password) > MAX_PASSWORD: return False
    proof = hmac.new(_proof_key, (stored + "\0" + password).encode(), "sha256").digest()
    now = time.time()
    if _proofs.get(proof, 0) > now: return True
    if not verify_hash(stored, password): return False
    _proofs[proof] = now + 300
    for k in [k for k, t in _proofs.items() if t < now]: _proofs.pop(k, None)
    return True

def client_ip(req):
    return (req.headers.get("CF-Connecting-IP") or "").strip() or (getattr(req, "client_address", None) or ("?",))[0]

def locked_for(ip):
    with _tries_lock:
        entry = _tries.get(ip)
        if entry and entry[1] > time.time(): return int(entry[1] - time.time()) + 1
        if entry and entry[1]: _tries.pop(ip, None)
    return 0

def note_failure(ip):
    with _tries_lock:
        entry = _tries.setdefault(ip, [0, 0])
        entry[0] += 1
        if entry[0] >= MAX_FAILS: entry[1] = time.time() + LOCK_SECONDS
        if len(_tries) > 5000:
            for k in [k for k, v in _tries.items() if v[1] < time.time() and k != ip]: _tries.pop(k, None)
    print("away: wrong password from %s (failure %d)" % (ip, entry[0]), file=sys.stderr, flush=True)  # never the submitted value

def gate(S, req, method, u):
    """The password door. True when this answered. Only the allow-list is ever passed on to the main server's own routes."""
    stored = stored_hash(S.BASE)
    if not stored: return False
    allowed = (method, u) in ALLOWED or (method == "GET" and (JOB_STREAM.fullmatch(u) or SESSION_GET.fullmatch(u)))
    if not allowed: return False
    supplied = req.headers.get(HEADER)
    if supplied is None:
        if (method, u) in NEEDS_PASSWORD: req.send(401, {"error": "password"}); return True
        return False  # no password: the old away rules (local-model chats, sync)
    ip = client_ip(req)
    wait = locked_for(ip)
    if wait:
        return send_locked(req, wait)
    if not password_ok(stored, supplied):
        note_failure(ip); time.sleep(FAIL_DELAY)
        wait = locked_for(ip)
        return send_locked(req, wait) if wait else (req.send(401, {"error": "password"}) or True)
    with _tries_lock: _tries.pop(ip, None)
    S.H.route(req, method)
    return True

def send_locked(req, wait):
    body = json.dumps({"error": "locked", "retryAfter": wait}).encode()
    req.send_response(429); req.send_header("Content-Type", "application/json"); req.send_header("Content-Length", str(len(body)))
    req.send_header("Retry-After", str(wait)); req.send_header("Cache-Control", "no-store"); req.end_headers(); req.wfile.write(body)
    return True

def token(base):
    path = os.path.join(base, "away-token")
    if not os.path.exists(path):
        with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f: f.write(secrets.token_urlsafe(32))
    with open(path) as f: return f.read().strip()

def address(S):
    """For the main server (full token only): where the tunnel is right now and the token that works there."""
    try:
        with S.urllib.request.urlopen("http://%s/quicktunnel" % METRICS, timeout=2) as r: host = json.load(r).get("hostname")
    except Exception: host = None
    return {"url": "https://" + host if host else "", "token": token(S.BASE)}

def local_models(S):
    # Ollama "cloud" models run on someone else's computers under the user's account, so they stay off.
    return [m for m in S.ollama_models() if "cloud" not in m["id"].lower()]

def is_local(chat): return bool(chat) and (chat.get("model") or {}).get("provider") == "ollama"

def syncable(chat):
    return isinstance(chat, dict) and (chat.get("model") or {}).get("provider") in {"claude", "codex", "ollama", "openrouter"}

def preserve_interruptions(cur, incoming):
    """Older sync clients may mark an unchanged partial reply complete after EOF."""
    partial = {m["id"]: m for m in (cur or {}).get("messages", [])
               if m.get("interrupted") and isinstance(m.get("id"), str)}
    if not partial: return
    for msg in incoming.get("messages", []):
        old = partial.get(msg["id"]) if isinstance(msg.get("id"), str) else None
        if old and msg.get("text") == old.get("text"):
            msg.update(done=False, interrupted=True)


def push_chat(S, sid, b):
    """A chat sent from outside. All supported chats, only their transcript fields, and the copy it replaces is kept."""
    cur = S.load_session(sid)
    job = S.jobs.get(sid)
    if not SESSION_ID.fullmatch(sid) or not syncable(b) or (cur and cur.get("deleted")): return {"kept": "refused"}
    if job and not job.done: return {"kept": "refused"}
    if not b.get("messages"): return {"kept": "draft"}
    sent = b.get("updated") if isinstance(b.get("updated"), int) else 0
    if cur and (cur.get("updated", 0) > sent or session_sync.would_lose_messages(cur, b)): return {"kept": "server", "updated": cur["updated"]}
    if cur:
        folder = os.path.join(S.BASE, "away-backups"); os.makedirs(folder, mode=0o700, exist_ok=True)
        S.write_json(os.path.join(folder, sid + ".json"), cur)
    model = b["model"]
    out = dict(cur or {})  # folder, permission and thread ids stay as home set them
    out.update(id=sid, title=str(b.get("title") or "")[:80], archived=bool(b.get("archived")), updated=min(sent, S.now_ms()),
               model={"id": str(model.get("id")), "name": str(model.get("name") or model.get("id")), "provider": model["provider"]})
    if isinstance(b.get("created"), int): out.setdefault("created", b["created"])
    keys = ("id", "role", "text", "created", "done", "interrupted", "stats", "usageEffort", "thinking", "activities", "systemPrompt", "route", "background")
    out["messages"] = [{k: m[k] for k in keys if k in m} for m in (b.get("messages") or []) if isinstance(m, dict)]
    preserve_interruptions(cur, out)
    S.save_session(out)
    return {"kept": "client"}

def clean_chat(S, b):
    """The only fields a request from outside may set. Returns (body, error)."""
    sid, prompt, model = b.get("sessionId"), b.get("prompt"), b.get("model") or {}
    if not (isinstance(sid, str) and SESSION_ID.fullmatch(sid) and isinstance(prompt, str) and prompt.strip()): return None, "Bad request."
    if model.get("provider") != "ollama" or model.get("id") not in {m["id"] for m in local_models(S)}:
        return None, "Away from home only the models installed on your server work. Pick one under Local."
    stored = S.load_session(sid)
    if stored and not is_local(stored): return None, "That chat uses another model. Start a new chat."
    out = {"sessionId": sid, "prompt": prompt, "model": {"id": model["id"], "name": str(model.get("name") or model["id"]), "provider": "ollama"},
           "title": str(b.get("title") or "")[:80], "permission": "readOnly", "noTools": True, "incognito": bool(b.get("incognito"))}
    if b.get("planMode") is True: out["planMode"] = True
    if b.get("think") is False: out["think"] = False
    options = S.clean_options(b.get("options"))  # same whitelist and limits as at home; noTools also caps num_ctx
    if isinstance(b.get("options"), dict):
        options.update({key: value for key, value in S.clean_budget(b["options"]).items() if key in b["options"]})
    if options: out["options"] = options
    if out["incognito"]:
        old = (b.get("session") or {}).get("messages") or []
        out["session"] = {"id": sid, "model": out["model"], "messages": [
            {"role": "user" if m.get("role") == "user" else "agent", "text": str(m.get("text") or "")} for m in old if isinstance(m, dict)]}
    return out, None

def clean_ollama(S, b):
    """The Mac app's direct route to Ollama: installed local models only, known fields only, modest limits. None when refused."""
    if not isinstance(b, dict) or b.get("model") not in {m["id"] for m in local_models(S)}: return None
    out = {k: b[k] for k in ("model", "messages", "tools", "stream", "think") if k in b}
    options = S.clean_options(b.get("options"))
    if "num_ctx" in options: options["num_ctx"] = min(options["num_ctx"], 32768)
    if options: out["options"] = options
    return out

def handler(S):
    key = token(S.BASE)
    started = set()  # chats started from outside: the only ones whose replies can be followed or stopped from outside

    class Away(S.H):
        timeout = 120

        def authed(self): return secrets.compare_digest(self.headers.get("Authorization", "").encode(), ("Bearer " + key).encode())

        def stream_type(self): return "application/x-ndjson"  # Cloudflare holds back text/event-stream on free tunnels

        def route(self, method):
            u = self.path.split("?")[0]
            q = dict(p.split("=", 1) for p in self.path.split("?", 1)[1].split("&") if "=" in p) if "?" in self.path else {}
            length = self.headers.get("Content-Length") or "0"
            if not length.isdigit() or int(length) > MAX_BODY or self.headers.get("Transfer-Encoding"):
                self.close_connection = True; return self.send(413, {"error": "too large"})
            # Always take the whole body off the wire: Cloudflare reuses connections, and leftovers would spoil the next request.
            data = self.rfile.read(int(length))
            self.raw_body = lambda: data
            self.body = lambda: json.loads(data) if data else {}
            if method == "GET" and not u.startswith(("/api/", "/ollama/")):
                return self.static(u) if u in PAGES else self.send(404, {"error": "not found"})
            if u == "/api/ping": return self.send(200, dict({"ok": True, "authed": self.authed()}, **({"sync": 2} if self.authed() else {})))
            if not self.authed(): return self.send(401, {"error": "unauthorized"})
            if u.startswith("/ollama/"):
                if (method, u[7:]) not in OLLAMA_PATHS: return self.send(404, {"error": "not found"})
                if u == "/ollama/api/chat":
                    try: wanted = clean_ollama(S, self.body())
                    except ValueError: wanted = None
                    if wanted is None: return self.send(400, {"error": "Only the models installed on your server work from outside."})
                    safe = json.dumps(wanted).encode(); self.raw_body = lambda: safe
                return self.ollama_proxy(method, u[7:])
            if gate(S, self, method, u): return
            if u == "/api/chat" and method == "POST":
                body, error = clean_chat(S, self.body())
                if error: return self.send(400, {"error": error})
                job, busy = S.start_chat(body)
                if busy: return self.send(409, {"error": "This chat is already running."})
                started.add(body["sessionId"]); return self.stream(job, 0)
            if u == "/api/sessions" and method == "GET":
                boundary = S.now_ms()
                rows = session_sync.listing(S.DATA, int(q.get("since", 0)), S.read_json, S.meta, syncable)
                return self.send(200, {"sessions": rows, "now": boundary})
            m = re.fullmatch(r"/api/sessions/([0-9A-Za-z-]+)", u)
            if m:  # nothing is deleted from outside, and only transcript fields can be written (see push_chat)
                if method == "PUT":
                    b = self.body()
                    with S.chat_start_lock:
                        result = push_chat(S, m.group(1), b if isinstance(b, dict) else {})
                    return self.send(200, result)
                if method == "DELETE": return self.send(200, {"ok": True})
                s = S.load_session(m.group(1))
                return self.send(200, s) if syncable(s) else self.send(404, {"error": "no such session"})
            if u == "/api/prefs":
                prefs = S.load_prefs()
                return self.send(200, {"enabled": ["ollama:" + x["id"] for x in local_models(S)], "folders": [], "prompts": {},
                                       "favorites": [f for f in prefs.get("favorites", []) if f.startswith("ollama:")], "updated": 0})
            if u == "/api/models":
                return self.send(200, {"claude": [], "codex": [], "openrouter": [], "codexLevels": [], "openrouterKey": False, "away": True, "planMode": True,
                                       "ollama": S.with_local_caps(S.with_speed(local_models(S)))})
            if u == "/api/usage": return self.send(200, {"claude": {}, "codex": {}})
            if (method, u) == ("GET", "/api/usage/history"):
                try: return self.send(200, S.usage_history.build(S.DATA, q, host_logs=False))
                except S.usage_history.RangeError as e: return self.send(400, {"error": str(e)})
            if u == "/api/credits": return self.send(200, {})
            if u == "/api/slash": return self.send(200, [])
            if u == "/api/folders": return self.send(200, {"favorites": [], "home": "", "mirrors": []})
            if u == "/api/modelinfo" and q.get("provider") != "openrouter":
                try: return self.send(200, S.ollama_info(q.get("id", "")))
                except Exception as e: return self.send(200, {"error": str(e)})
            if u.startswith("/api/images/file/") and method in ("GET", "PUT"): return self.picture(method, u[17:])
            m = re.fullmatch(r"/api/jobs/([0-9A-Za-z-]+)/stream", u)
            if m:
                job = S.jobs.get(m.group(1)) if m.group(1) in started else None
                return self.stream(job, int(q.get("from", 0))) if job else self.send(404, {"error": "no job"})
            if u == "/api/stop" and method == "POST":
                sid = self.body().get("sessionId")
                job = S.jobs.get(sid) if sid in started else None
                if job and not job.done: job.cancel()
                return self.send(200, {"ok": True})
            self.send(404, {"error": "not found"})

    return Away

def serve(S):
    server = S.Server(("127.0.0.1", PORT), handler(S))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server
