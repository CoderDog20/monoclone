"""Away password gate, with a fake main server (no Claude, no real data). Random password each run."""
import http.client, io, json, os, secrets, tempfile, threading, unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from types import SimpleNamespace
from unittest.mock import patch
import contextlib
import away

class FakeMain(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def send(self, code, obj=None, **k):
        data = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def route(self, method):  # stands for the main server's own routes
        self.send(200, {"main": True, "path": self.path.split("?")[0]})
    def ollama_proxy(self, method, path): self.send(200, {"ollama": path})
    def stream_type(self): return "x"
    def do_GET(self): self.route("GET")
    def do_POST(self): self.route("POST")

class AwayPasswordTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(); base = self.dir.name
        self.password = secrets.token_urlsafe(18)
        away._tries.clear(); away._proofs.clear()
        self.delay = patch.object(away, "FAIL_DELAY", 0); self.delay.start()
        S = SimpleNamespace(H=FakeMain, BASE=base, DATA=base, jobs={}, load_session=lambda s: None,
            local_models=lambda: [], ollama_models=lambda: [{"id": "tiny:1b"}], clean_options=lambda o: {}, clean_budget=lambda o: {})
        S.Server = ThreadingHTTPServer
        self.S = S
        with patch.object(away, "token", return_value="tok"):
            self.srv = ThreadingHTTPServer(("127.0.0.1", 0), away.handler(S))
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
    def tearDown(self):
        self.srv.shutdown(); self.srv.server_close(); self.delay.stop(); self.dir.cleanup()
    def enable(self):
        with open(os.path.join(self.dir.name, away.HASH_FILE), "w") as f: f.write(away.make_hash(self.password))
    def call(self, method, path, password=None, token="tok", body=None, ip=None):
        c = http.client.HTTPConnection("127.0.0.1", self.srv.server_port, timeout=10)
        h = {"Content-Type": "application/json"}
        if token: h["Authorization"] = "Bearer " + token
        if password is not None: h[away.HEADER] = password
        if ip: h["CF-Connecting-IP"] = ip
        c.request(method, path, json.dumps(body or {}) if method == "POST" else None, h)
        r = c.getresponse(); data = r.read(); c.close()
        try: parsed = json.loads(data or b"{}")
        except ValueError: parsed = {}
        return r.status, parsed, r

    def test_off_means_routes_unreachable(self):
        for m, p in [("POST", "/api/steer"), ("POST", "/api/workers/stop"), ("POST", "/api/steer/cancel")]:
            self.assertEqual(self.call(m, p, password=self.password)[0], 404, p)
        self.assertEqual(self.call("GET", "/api/jobs/abcdefgh/stream", password=self.password)[0], 404)
        self.assertFalse(os.path.exists(os.path.join(self.dir.name, away.HASH_FILE)))

    def test_right_password_reaches_main_routes(self):
        self.enable()
        for m, p in [("POST", "/api/chat"), ("POST", "/api/steer"), ("POST", "/api/steer/cancel"), ("POST", "/api/stop"), ("POST", "/api/workers/stop"),
                     ("GET", "/api/jobs/abcdefgh/stream"), ("GET", "/api/sessions/abcdefgh")]:
            s, b, _ = self.call(m, p, password=self.password)
            self.assertEqual((s, b.get("main"), b.get("path")), (200, True, p), p)

    def test_wrong_or_missing_password_is_401(self):
        self.enable()
        s, b, _ = self.call("POST", "/api/steer", password="not-it"); self.assertEqual((s, b), (401, {"error": "password"}))
        s, b, _ = self.call("POST", "/api/steer"); self.assertEqual((s, b), (401, {"error": "password"}))
        self.assertEqual(self.call("POST", "/api/workers/stop", password="")[0], 401)

    def test_token_still_required(self):
        self.enable()
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, token=None)[0], 401)
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, token="other")[0], 401)
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, token="other")[1], {"error": "unauthorized"})

    def test_lockout_after_five_then_429_and_success_resets(self):
        self.enable()
        for _ in range(2): self.assertEqual(self.call("POST", "/api/steer", password="bad", ip="9.9.9.9")[0], 401)
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, ip="9.9.9.9")[0], 200)  # reset
        for _ in range(4): self.assertEqual(self.call("POST", "/api/steer", password="bad", ip="9.9.9.9")[0], 401)
        s, b, r = self.call("POST", "/api/steer", password="bad", ip="9.9.9.9")
        self.assertEqual(s, 429); self.assertGreater(int(r.getheader("Retry-After")), 800)
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, ip="9.9.9.9")[0], 429)  # even the right one while locked
        self.assertEqual(self.call("POST", "/api/steer", password=self.password, ip="8.8.8.8")[0], 200)  # other clients unaffected

    def test_failures_are_logged_without_the_value(self):
        self.enable(); err = io.StringIO()
        with contextlib.redirect_stderr(err): self.call("POST", "/api/steer", password="secret-guess-123", ip="7.7.7.7")
        self.assertIn("7.7.7.7", err.getvalue()); self.assertNotIn("secret-guess-123", err.getvalue())

    def test_everything_else_stays_unreachable(self):
        self.enable()
        for m, p in [("GET", "/api/desktop/terminal"), ("POST", "/api/desktop/terminal"), ("POST", "/api/files/get"), ("POST", "/api/files/put"),
                     ("GET", "/api/folders/x"), ("POST", "/api/models/install"), ("PUT", "/api/prefs"), ("GET", "/api/away"), ("POST", "/api/files/manifest")]:
            s, b, _ = self.call(m, p, password=self.password)
            self.assertNotEqual(b.get("main"), True, p); self.assertIn(s, (404, 405, 501), p)

    def test_local_model_proxy_unaffected(self):
        for on in (False, True):
            if on: self.enable()
            for pw in (None, "bad-but-ignored-here"):
                s, b, _ = self.call("POST", "/ollama/api/chat", password=pw, body={"model": "tiny:1b", "messages": []})
                self.assertEqual((s, b), (200, {"ollama": "/api/chat"}))
            self.assertEqual(self.call("GET", "/ollama/api/tags")[1], {"ollama": "/api/tags"})
        self.assertFalse(away._tries)  # the proxy never counts password failures

    def test_chat_without_password_keeps_old_rules(self):
        self.enable()
        s, b, _ = self.call("POST", "/api/chat", body={"sessionId": "abcdefgh", "prompt": "hi", "model": {"provider": "claude", "id": "x"}})
        self.assertEqual(s, 400); self.assertNotIn("main", b)

    def test_hash_format(self):
        h = away.make_hash("correct horse battery")
        self.assertTrue(h.startswith("pbkdf2-sha256$600000$")); self.assertNotIn("correct", h)
        self.assertTrue(away.verify_hash(h, "correct horse battery")); self.assertFalse(away.verify_hash(h, "wrong"))
        self.assertFalse(away.verify_hash("garbage", "x"))

if __name__ == "__main__": unittest.main()
