"""A stand-in MonoClone server for screenshots and tests of the iPhone app in the Simulator (and of the web pages).
Everything stays in memory on 127.0.0.1; nothing is read from or written to the real server or ~/.monoclone-server.

    python3 scripts/mock_server.py [port]        (default 8799, token "test")

/api/chat writes a short scripted reply. Words in the message choose the script:
  "ask"   the reply ends with a question (the box offers it)
  "slow"  the reply keeps going for 25 seconds, so queued messages and Stop can be tried
"""
import json, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = "test"
NOW = lambda: int(time.time() * 1000)
MODEL = {"id": "sonnet", "name": "Claude Sonnet", "provider": "claude"}
LOCAL = [{"id": "qwen3:8b", "name": "qwen3:8b", "provider": "ollama", "thinkingValues": [False, True]},
         {"id": "gpt-oss:20b", "name": "gpt-oss:20b", "provider": "ollama", "thinkingValues": ["low", "medium", "high"]},
         {"id": "qwen3:4b", "name": "qwen3:4b", "provider": "ollama", "thinkingValues": [True]}]
PREFS = {"enabled": [], "favorites": [], "folders": ["/home/user/project"], "prompts": {"subscription": "", "local": "", "cloud": ""}, "projects": [], "settings": {}}
SESSIONS = {}
STOPS = set()


def seed():
    t = NOW()
    sid = "11111111-2222-4333-8444-555555555555"
    SESSIONS[sid] = {"id": sid, "title": "Pick a colour", "folder": "/home/user/project", "model": MODEL, "created": t - 60000, "updated": t - 5000, "messages": [
        {"id": str(uuid.uuid4()), "role": "user", "text": "Paint the header. Which colour?", "created": t - 60000, "done": True},
        {"id": str(uuid.uuid4()), "role": "agent", "text": "I can paint it now. The page already uses a dark theme, so a soft colour fits.", "created": t - 59000, "done": True,
         "activities": [{"id": "a1", "title": "Read", "detail": "web/style.css", "status": "completed", "at": 0}],
         "ask": {"question": "Which colour should the header be?", "options": ["Navy", "Sky blue", "Leave it dark"]}}]}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def reply(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def route(self, method):
        path = self.path.split("?")[0]
        if path == "/api/ping": return self.reply(200, {"authed": self.headers.get("Authorization") == "Bearer " + TOKEN})
        if self.headers.get("Authorization") != "Bearer " + TOKEN: return self.reply(401, {"error": "unauthorized"})
        if path == "/api/prefs":
            if method == "PUT":
                b = self.body()
                for k in ("enabled", "favorites", "folders", "prompts", "projects"):
                    if k in b: PREFS[k] = b[k]
                if isinstance(b.get("settings"), dict): PREFS["settings"].update(b["settings"])
            return self.reply(200, PREFS)
        if path == "/api/models": return self.reply(200, {"claude": [MODEL, {"id": "opus", "name": "Claude Opus", "provider": "claude"}], "codex": [{"id": "gpt-5.5", "name": "GPT-5.5", "provider": "codex"}], "ollama": LOCAL, "openrouter": [], "codexLevels": ["low", "medium", "high", "xhigh"], "openrouterKey": True})
        if path == "/api/usage": return self.reply(200, {"claude": {"5h": {"percent": 34, "resetsAt": NOW() + 7200000}, "week": {"percent": 61, "resetsAt": NOW() + 86400000 * 3}}, "codex": {"5h": {"percent": 8, "resetsAt": NOW() + 3600000}, "week": {"percent": 22, "resetsAt": NOW() + 86400000}}})
        if path == "/api/credits": return self.reply(200, {"left": 7.42, "total": 10, "used": 2.58})
        if path == "/api/folders": return self.reply(200, {"home": "/home/user", "mirrors": []})
        if path == "/api/slash": return self.reply(200, [])
        if path == "/api/sessions": return self.reply(200, {"sessions": [{"id": s["id"], "updated": s["updated"], "working": s.get("working", False), "title": s["title"], "count": len(s["messages"])} for s in SESSIONS.values()], "now": NOW()})
        if path.startswith("/api/sessions/"):
            sid = path.rsplit("/", 1)[1]
            if method == "GET": return self.reply(200, SESSIONS[sid]) if sid in SESSIONS else self.reply(404, {"error": "no such session"})
            if method == "PUT":
                b = self.body(); cur = SESSIONS.get(sid)
                if cur and cur.get("updated", 0) > b.get("updated", 0): return self.reply(200, {"kept": "server", "updated": cur["updated"]})
                b["id"] = sid; SESSIONS[sid] = b; return self.reply(200, {"kept": "client"})
            if method == "DELETE": SESSIONS.pop(sid, None); return self.reply(200, {"ok": True})
        if path == "/api/stop": STOPS.add(self.body().get("sessionId")); return self.reply(200, {"ok": True})
        if path == "/api/steer": return self.reply(200, {"ok": False})
        if path == "/api/chat" and method == "POST": return self.chat(self.body())
        if path.startswith("/api/jobs/"): return self.reply(404, {"error": "no job"})
        return self.reply(200, {})

    def chat(self, b):
        sid, prompt = b["sessionId"], b["prompt"]
        sess = b.get("session") if b.get("incognito") else SESSIONS.get(sid) or {"id": sid, "title": b.get("title") or prompt[:48], "folder": b.get("folder", ""), "model": b.get("model") or MODEL, "created": NOW(), "messages": []}
        sess = dict(sess); sess["messages"] = list(sess.get("messages") or [])
        sess["messages"].append({"id": str(uuid.uuid4()), "role": "user", "text": prompt, "created": NOW(), "done": True})
        msg = {"id": str(uuid.uuid4()), "role": "agent", "text": "", "activities": [], "created": NOW(), "done": False}
        sess["messages"].append(msg)
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Cache-Control", "no-cache"); self.end_headers()
        STOPS.discard(sid)
        def emit(ev): self.wfile.write(("data: " + json.dumps(ev) + "\n\n").encode()); self.wfile.flush()
        words = ("Side answer: four." if "Side question" in prompt else
                 "Here is a plan. I will look at the page first, then change only the header." if "ask" in prompt.lower() else
                 "Working on it, one step at a time." if "slow" in prompt.lower() else "Done. " + prompt[:60])
        try:
            for w in words.split(" "):
                if sid in STOPS: break
                msg["text"] += w + " "; emit({"t": "text", "v": w + " "}); time.sleep(0.08)
            if "slow" in prompt.lower():
                end = time.time() + 25
                while time.time() < end and sid not in STOPS: time.sleep(0.3)
            msg["text"] = msg["text"].strip()
            if "ask" in prompt.lower() and "Side question" not in prompt:
                q = {"question": "Which colour should the header be?", "options": ["Navy", "Sky blue", "Leave it dark"]}
                msg["ask"] = q; emit({"t": "ask", "v": q})
            msg["done"] = True; emit({"t": "done"})
        except (BrokenPipeError, ConnectionResetError):
            msg["done"] = True
        if not b.get("incognito"): sess["updated"] = NOW(); SESSIONS[sid] = sess

    def do_GET(self): self.route("GET")
    def do_POST(self): self.route("POST")
    def do_PUT(self): self.route("PUT")
    def do_DELETE(self): self.route("DELETE")


if __name__ == "__main__":
    seed()
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8799
    print("mock MonoClone server on http://127.0.0.1:%d  token %s" % (port, TOKEN), flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
