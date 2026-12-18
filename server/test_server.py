# Starts the real server with a fake Ollama and a throwaway HOME. Run: python3 server/test_server.py
# Checks what home and away (Cloudflare) requests may do.
import json, os, subprocess, sys, tempfile, threading, time, urllib.request, urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
seen = []
class F(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def reply(self, d):
        self.send_response(200); self.send_header("Content-Length", str(len(d))); self.end_headers(); self.wfile.write(d)
    def do_GET(self):
        self.reply(json.dumps({"models": [{"name": "tiny:1b", "size": 10, "details": {}}]} if self.path == "/api/tags" else {"models": []}).encode())
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/api/show": return self.reply(json.dumps({"capabilities": ["completion", "tools", "thinking"], "model_info": {}}).encode())
        if self.path == "/api/generate": return self.reply(b'{"response":"Title"}')
        seen.append(body); self.reply(b'{"message":{"content":"hello"}}\n{"done":true}\n')
fake = ThreadingHTTPServer(("127.0.0.1", 0), F); fake.daemon_threads = True; threading.Thread(target=fake.serve_forever, daemon=True).start()
home = tempfile.mkdtemp()
env = dict(os.environ, HOME=home, MONOCLONE_PORT="18797", MONOCLONE_AWAY_PORT="18798", MONOCLONE_TUNNEL_METRICS="127.0.0.1:1", OLLAMA_URL="http://127.0.0.1:%d" % fake.server_port)
srv = subprocess.Popen([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "server.py")], env=env, stdout=subprocess.DEVNULL)
def chat(port, name, sid):
    for _ in range(100):
        try:
            tok = open(home + "/.monoclone-server/" + name).read().strip()
            body = {"sessionId": sid, "prompt": "what time is it", "permission": "readOnly", "model": {"id": "tiny:1b", "name": "Tiny", "provider": "ollama"}, "options": {"top_p": 0.5}, "think": False}
            req = urllib.request.Request("http://127.0.0.1:%d/api/chat" % port, json.dumps(body).encode(), {"Authorization": "Bearer " + tok})
            seen.clear(); urllib.request.urlopen(req, timeout=30).read()
            sent = [b for b in seen if b.get("messages") and b["messages"][0]["role"] == "system"][-1]
            return sent, sorted(t["function"]["name"] for t in sent.get("tools", []))
        except (urllib.error.URLError, FileNotFoundError, ConnectionError): time.sleep(0.2)
    raise SystemExit("server never answered")
try:
    sent, names = chat(18797, "token", "aaaaaaaa-home")
    assert {"get_datetime", "web_search", "web_fetch"} <= set(names), names
    assert sent["keep_alive"] == "30m" and sent["options"]["top_p"] == 0.5 and sent["think"] is False, sent
    sent, names = chat(18798, "away-token", "bbbbbbbb-away")
    assert names == ["get_datetime"], names
    assert "web_search" not in sent["messages"][0]["content"]
    def call(port, name, path, body=None, method=None):
        tok = open(home + "/.monoclone-server/" + name).read().strip()
        req = urllib.request.Request("http://127.0.0.1:%d%s" % (port, path), json.dumps(body).encode() if body is not None else None, {"Authorization": "Bearer " + tok}, method=method)
        try:
            with urllib.request.urlopen(req, timeout=30) as r: return json.load(r)
        except urllib.error.HTTPError as e: return {"status": e.code}
    away = lambda *a, **k: call(18798, "away-token", *a, **k)
    # Neither token opens the other door, and outside there is no terminal, files or model downloads.
    assert call(18798, "token", "/api/models")["status"] == 401 and call(18797, "away-token", "/api/models")["status"] == 401
    for path in ["/api/desktop/terminal", "/api/files/get", "/ollama/api/pull", "/api/away"]:
        assert away(path, {})["status"] in (403, 404), path
    # Away transcript sync supports every provider, without remote execution or project settings.
    now = int(time.time() * 1000); sid = "11111111-2222-3333-4444-555555555555"
    chat_doc = {"id": sid, "title": "t", "model": {"id": "tiny:1b", "provider": "ollama"}, "updated": now, "folder": "/etc", "permission": "full",
                "messages": [{"id": "m", "role": "user", "text": "hi"}]}
    assert away("/api/sessions/" + sid, chat_doc, "PUT") == {"kept": "client"}
    got = call(18797, "token", "/api/sessions/" + sid)
    assert "folder" not in got and "permission" not in got, got
    away("/api/sessions/" + sid, method="DELETE")
    assert call(18797, "token", "/api/sessions/" + sid)["messages"]
    for provider in ("claude", "codex", "openrouter"):
        paid_id = sid[:-1] + str(("claude", "codex", "openrouter").index(provider) + 6)
        paid = dict(chat_doc, id=paid_id, model={"id": "paid", "provider": provider})
        assert away("/api/sessions/" + paid_id, paid, "PUT") == {"kept": "client"}
        got = away("/api/sessions/" + paid_id)
        assert got["model"]["provider"] == provider and "permission" not in got and "folder" not in got
        assert paid_id in [m["id"] for m in away("/api/sessions?since=0")["sessions"]]
        assert away("/api/chat", {"sessionId":paid_id, "prompt":"execute", "model":paid["model"]})["status"] == 400
    assert away("/api/ping")["sync"] == 2
    # A chat saved long ago but only sent now (a phone that was offline) must still reach the other devices.
    full = lambda *a, **k: call(18797, "token", *a, **k)
    # A chat started through /api/chat on this server is marked served here; one a client uploaded is not,
    # and a later upload without the mark cannot remove it.
    assert full("/api/sessions/aaaaaaaa-home")["servedBy"] == "server"
    assert {m["id"]: m.get("servedBy") for m in full("/api/sessions?since=0")["sessions"]}["aaaaaaaa-home"] == "server"
    assert full("/api/sessions/" + sid).get("servedBy") is None
    root = "/Users/fixture/GitHub/Empty"
    assert not full("/api/files/manifest", {"root":root}, "POST")["exists"]
    assert full("/api/files/prepare", {"root":root}, "POST")["ok"]
    assert full("/api/files/manifest", {"root":root}, "POST")["exists"]
    original = full("/api/sessions/aaaaaaaa-home")["messages"]
    mac_doc = dict(chat_doc, updated=int(time.time() * 1000) + 5000, servedBy=None); mac_doc.pop("servedBy")
    assert full("/api/sessions/aaaaaaaa-home", dict(mac_doc, id="aaaaaaaa-home"), "PUT")["kept"] == "client"
    assert full("/api/sessions/aaaaaaaa-home")["servedBy"] == "server"
    # A newer timestamp on a stale upload must not erase the server's completed turn.
    assert full("/api/sessions/aaaaaaaa-home")["messages"] == original
    path = "/api/sessions/aaaaaaaa-home"
    stale = dict(mac_doc, id="aaaaaaaa-home", messages=original[:1], updated=mac_doc["updated"]+1000)
    for endpoint in [full, away]:
        assert endpoint(path, stale, "PUT")["kept"] == "server"
        assert full(path)["messages"] == original
        divergent = dict(stale, messages=[dict(original[0], text="different turn"), original[1]])
        assert endpoint(path, divergent, "PUT")["kept"] == "server"
        assert full(path)["messages"] == original
    assert call(18797, "away-token", "/api/usage/history")["status"] == 401
    assert full("/api/usage/history?days=999999999")["status"] == 400
    history_day = time.strftime("%Y-%m-%d")
    snapshot = {"rows": [{"date": history_day, "provider": "claude", "model": "fixture-model",
                          "input": 100, "cached": 85, "output": 12, "requests": 2}]}
    assert away("/api/usage/history/mac", snapshot, "PUT")["status"] == 404
    assert full("/api/usage/history/mac", snapshot, "PUT")["ok"]
    # Mac-only Claude logins: bad rows dropped, good ones read back for the phone.
    assert full("/api/usage/accounts")["accounts"] == []
    sent_rows = {"accounts": [{"id": "father", "label": "Father", "5h": {"percent": 40, "resetsAt": 1800000000000}}, {"id": "", "label": "x"}, {"id": "bad", "5h": {"percent": "x"}}]}
    assert full("/api/usage/accounts", sent_rows, "PUT")["accounts"] == 1
    got = full("/api/usage/accounts")["accounts"]
    assert len(got) == 1 and got[0]["id"] == "father" and got[0]["5h"]["percent"] == 40.0 and "week" not in got[0], got
    history = full("/api/usage/history?days=7")
    assert history["macSnapshot"]["rows"] == 1 and history["totals"]["cached"] == 85
    assert away("/api/usage/history?days=7")["macSnapshot"] is None
    with urllib.request.urlopen("http://127.0.0.1:18798/usage_history.js", timeout=10) as asset:
        assert "UsageHistoryUI" in asset.read().decode()
    from pathlib import Path
    web = Path(__file__).with_name("web")
    for url, file in [("/desktop", "desktop.html"), ("/desktop/", "desktop.html"), ("/desktop/desktop.js", "desktop.js"), ("/", "index.html")] + [
            ("/" + str(f.relative_to(web)), str(f.relative_to(web))) for f in web.rglob("*") if f.is_file()]:
        with urllib.request.urlopen("http://127.0.0.1:18797" + url + "?v=144", timeout=10) as asset:
            assert "no-cache" in asset.headers["Cache-Control"], url
            assert asset.read() == (web / file).read_bytes(), url
            if file == "monoclone-icon.png": assert asset.headers.get_content_type() == "image/png"
    with urllib.request.urlopen("http://127.0.0.1:18798/monoclone-icon.png", timeout=10) as asset:
        assert asset.read() == (web / "monoclone-icon.png").read_bytes()
    mark = full("/api/sessions?since=0")["now"]
    partial_id = "aaaaaaaa-partial"
    doc = dict(chat_doc, updated=10, autoRoute=True, jev=True, autoroute=True,
               messages=[dict(id="reply", role="agent", text="partial", done=False, interrupted=True)])
    path = "/api/sessions/" + partial_id
    assert full(path, doc, "PUT")["kept"] == "client"
    assert not {"autoRoute", "jev", "autoroute"}.intersection(full(path))
    doc["messages"] = [dict(id="reply", role="agent", text="partial", done=True)]
    for request in (full, away):
        doc["updated"] += 1
        assert request(path, doc, "PUT")["kept"] == "client"
        reply = request(path)["messages"][-1]
        assert reply["interrupted"] and not reply["done"]
    late = "99999999-0000-0000-0000-000000000000"
    full("/api/sessions/" + late, {"id": late, "title": "late", "model": {"id": "tiny:1b", "provider": "ollama"}, "updated": mark - 3600000, "messages": [{"role": "user", "text": "sent while offline"}]}, "PUT")
    assert late in [m["id"] for m in full("/api/sessions?since=%d" % (mark - 5000))["sessions"]]
    assert late in [m["id"] for m in away("/api/sessions?since=%d" % (mark - 5000))["sessions"]]
    # Picture bytes use the away token as well, without exposing the home token.
    name = "a" * 32 + ".png"
    away_token = open(home + "/.monoclone-server/away-token").read().strip()
    picture_url = "http://127.0.0.1:18798/api/images/file/" + name
    headers = {"Authorization": "Bearer " + away_token}
    with urllib.request.urlopen(urllib.request.Request(picture_url, b"\x89PNG test", headers, method="PUT")) as r: assert json.load(r)["ok"]
    with urllib.request.urlopen(urllib.request.Request(picture_url, headers=headers)) as r: assert r.read() == b"\x89PNG test"
    # Drafts never enter the server listing or overwrite an existing sent conversation.
    draft = "12121212-0000-0000-0000-000000000000"
    assert full("/api/sessions/" + draft, {"id": draft, "updated": mark + 1, "messages": []}, "PUT") == {"kept": "draft"}
    assert draft not in [m["id"] for m in full("/api/sessions?since=0")["sessions"]]
    assert full("/api/sessions/" + late, {"updated": mark + 10000, "messages": []}, "PUT") == {"kept": "draft"}
    assert full("/api/sessions/" + late)["messages"]
    # Settings merge key by key.
    full("/api/prefs", {"settings": {"effort": "high", "think": True}}, "PUT")
    full("/api/prefs", {"settings": {"think": False}}, "PUT")
    assert full("/api/prefs")["settings"] == {"effort": "high", "think": False}

    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import extras, images
    assert extras.is_story(["tell me a story about a fox"]) and extras.is_story(["write a story", "keep going"])
    assert not extras.is_story(["how tall is Everest?"]) and not extras.is_story(["write a story", "what is 2+2?"])
    said = "[fictional] The fox ran [likely] home. **[confirmed]**\n[speculation] It slept [3] hours."
    want = "The fox ran home.\nIt slept [3] hours."
    for size in (1, 3, 7, 500):  # a tag split anywhere must still go
        t = extras.TagStripper()
        got = "".join(t.feed(said[i:i + size]) for i in range(0, len(said), size)) + t.end()
        assert got == want, (size, got)
    assert extras.can_screenshot("claude", "auto") and not extras.can_screenshot("ollama", "auto") and not extras.can_screenshot("claude", "readOnly")
    work = tempfile.mkdtemp(); images.DIR = os.path.join(work, "store")
    with open(os.path.join(work, "shot.png"), "wb") as f: f.write(b"\x89PNG fake")
    with open(os.path.join(work, "notes.png"), "wb") as f: f.write(b"SECRET text")
    out = extras.attach_pictures("![page](%s/shot.png) ![x](%s/notes.png) ![y](/etc/hosts.png)" % (work, work), work)
    assert "![page](mc-image:" in out and "notes.png" in out and "/etc/hosts.png" in out, out
    # The phone note goes only to agents that can run something, and the story note only to stories.
    def system_for(extra, sid, prompt="hi", permission="full"):
        body = dict({"sessionId": sid, "prompt": prompt, "permission": permission, "model": {"id": "tiny:1b", "name": "Tiny", "provider": "ollama"}}, **extra)
        seen.clear(); urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:18797/api/chat", json.dumps(body).encode(),
            {"Authorization": "Bearer " + open(home + "/.monoclone-server/token").read().strip()}), timeout=30).read()
        return [b for b in seen if b.get("messages") and b["messages"][0]["role"] == "system"][-1]["messages"][0]["content"]
    assert "<phone_user>" in system_for({"client": "phone"}, "cccccccc-phone")
    assert "<phone_user>" not in system_for({}, "dddddddd-mac")
    assert "<phone_user>" not in system_for({"client": "phone"}, "eeeeeeee-ro", permission="readOnly")
    assert "asking for fiction" in system_for({}, "ffffffff-story", prompt="tell me a story")
    # Check the tools actually offered to a project lead, including legacy clients.
    lead_sid = "aaaa1111-lead"
    full("/api/prefs", {"projects": [{"id": "p1", "name": "Demo", "leadChat": lead_sid}]}, "PUT")
    for fields, expected in [({"permission": "readOnly"}, "readOnly"), ({"permission": "autoEdits"}, "autoEdits"),
                             ({}, "full"), ({"permission": "full", "planMode": True}, "readOnly")]:
        body = dict(sessionId=lead_sid, projectId="p1", prompt="inspect", folder=home,
                    model={"id": "tiny:1b", "name": "Tiny", "provider": "ollama"}, **fields)
        seen.clear()
        req = urllib.request.Request("http://127.0.0.1:18797/api/chat", json.dumps(body).encode(),
                                     {"Authorization": "Bearer " + open(home + "/.monoclone-server/token").read().strip()})
        with urllib.request.urlopen(req, timeout=30) as response: response.read()
        tools = {t["function"]["name"] for t in seen[-1]["tools"]}
        assert "read_file" in tools and ("write_file" in tools) == (expected != "readOnly"), tools
        assert ("run_command" in tools) == (expected == "full"), tools
        assert full("/api/sessions/" + lead_sid)["messages"][-1]["requestedPermission"] == expected
    # A message added while a reply runs goes into that reply. A stand-in "claude" plays the CLI.
    os.makedirs(home + "/.local/bin", exist_ok=True)
    with open(home + "/.local/bin/claude", "w") as f: f.write("""#!/usr/bin/env python3
import json, sys
def say(o): print(json.dumps(o), flush=True)
def words(line): return json.loads(line)["message"]["content"][0]["text"]
def text(t): say({"type": "stream_event", "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": t}}})
first = words(sys.stdin.readline()); text("working on it")
extra = words(sys.stdin.readline())
say({"type": "user", "isReplay": True, "message": {"role": "user", "content": [{"type": "text", "text": extra}]}})
text("also done"); say({"type": "result", "result": "ok"})
sys.stdin.read()   # leaves only once the input is closed
""")
    os.chmod(home + "/.local/bin/claude", 0o755)
    model = {"id": "haiku", "name": "Haiku", "provider": "claude"}
    got_events = []
    def follow():
        body = {"sessionId": "abababab-steer", "prompt": "do the thing", "model": model, "permission": "auto", "folder": home}
        with urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:18797/api/chat", json.dumps(body).encode(),
                {"Authorization": "Bearer " + open(home + "/.monoclone-server/token").read().strip()}), timeout=30) as r:
            got_events.extend(json.loads(l[5:]) for l in r if l.startswith(b"data:"))
    t = threading.Thread(target=follow); t.start()
    for _ in range(100):
        if got_events or "working on it" in json.dumps(full("/api/sessions/abababab-steer")): break
        time.sleep(0.1)
    for unknown in ("no-such-job", None, []):
        assert full("/api/steer/cancel", {"sessionId": unknown, "text": "and this"}, "POST") == {
            "ok": False, "removed": False, "error": "unknown job"}
    assert full("/api/steer", {"sessionId": "abababab-steer", "text": "plan", "model": model,
                               "permission": "auto", "planMode": True}, "POST") == {"ok": False}
    # A different permission must not slip into the running reply.
    assert full("/api/steer", {"sessionId": "abababab-steer", "text": "and this", "model": model, "permission": "full"}, "POST") == {"ok": False}
    assert full("/api/steer", {"sessionId": "abababab-steer", "text": "and this", "model": model, "permission": "auto"}, "POST") == {"ok": True}
    # Cancelling: text already written to Claude cannot be taken back; nothing is left to cancel for an unknown text.
    assert full("/api/steer/cancel", {"sessionId": "abababab-steer", "text": "and this"}, "POST") == {"ok": False, "removed": False, "error": "already delivered"}
    assert full("/api/steer/cancel", {"sessionId": "abababab-steer", "text": "never sent"}, "POST") == {"ok": True, "removed": False}
    t.join(30); assert not t.is_alive(), "the reply never ended"
    assert {"t": "delivered", "v": "and this"} in got_events, got_events
    said = [(m["role"], m["text"], m["done"]) for m in full("/api/sessions/abababab-steer")["messages"]]
    assert said == [("user", "do the thing", True), ("agent", "working on it", True), ("user", "and this", True), ("agent", "also done", True)], said
    # Codex follow-ups interrupt the old process and resume the same thread.
    with open(home + "/.local/bin/codex", "w") as f: f.write('''#!/usr/bin/env python3
import json, sys, time, signal
# Keep the first steer pending until the test cancels it. The second interrupts normally.
def first_interrupt(*args):
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
signal.signal(signal.SIGTERM, first_interrupt)
def say(o): print(json.dumps(o), flush=True)
prompt = sys.stdin.read()
say({"type": "thread.started", "thread_id": "test-steer-thread"})
if "resume" in sys.argv:
    assert "test-steer-thread" in sys.argv
    say({"type": "item.completed", "item": {"id": "answer", "type": "agent_message", "text": "resumed: " + prompt}})
else:
    say({"type": "item.started", "item": {"id": "cmd", "type": "command_execution", "command": "sleep 20"}})
    time.sleep(20)
    say({"type": "item.completed", "item": {"id": "answer", "type": "agent_message", "text": "OLD RUN FINISHED"}})
say({"type":"turn.completed"})
''')
    os.chmod(home + "/.local/bin/codex", 0o755)
    model = {"id": "test", "name": "Codex", "provider": "codex"}
    got_events.clear()
    t = threading.Thread(target=follow); t.start()
    for _ in range(100):
        current = full("/api/sessions/abababab-steer")
        if current["messages"][-1].get("activities"): break
        time.sleep(0.1)
    pending = {"sessionId": "abababab-steer", "text": "cancel this", "model": model}
    assert full("/api/steer", pending, "POST") == {"ok": True}
    assert full("/api/steer/cancel", pending, "POST") == {"ok": True, "removed": True}
    assert full("/api/steer/cancel", pending, "POST") == {"ok": True, "removed": False}
    assert full("/api/steer", {"sessionId": "abababab-steer", "text": "new direction", "model": model, "permission": "auto"}, "POST") == {"ok": True}
    t.join(10); assert not t.is_alive(), "Codex follow-up waited for the old reply"
    assert {"t": "delivered", "v": "new direction"} in got_events, got_events
    transcript = full("/api/sessions/abababab-steer")["messages"]
    assert "cancel this" not in json.dumps(transcript)
    assert full("/api/steer/cancel", {"sessionId": "abababab-steer", "text": "new direction"}, "POST") == {"ok": False, "removed": False, "error": "already delivered"}
    assert transcript[-1]["done"] is True
    assert transcript[-1]["text"].strip() == "resumed: new direction", transcript
    assert "OLD RUN FINISHED" not in json.dumps(transcript), transcript
    assert transcript[-3]["activities"][0]["status"] == "interrupted", transcript
    # A tool image omitted from exec stdout must still arrive in the phone stream.
    with open(home + "/.local/bin/codex", "w") as f: f.write('''#!/usr/bin/env python3
import base64, datetime, json, os, sys
sys.stdin.read()
thread = "phone-screenshot-thread"
def say(o): print(json.dumps(o), flush=True)
say({"type":"thread.started", "thread_id":thread})
folder = os.path.expanduser("~/.codex/sessions/2026")
os.makedirs(folder, exist_ok=True)
image = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a+BsAAAAASUVORK5CYII="
event = {"timestamp":datetime.datetime.now(datetime.timezone.utc).isoformat(), "type":"response_item", "payload":{"type":"custom_tool_call_output", "output":[{"type":"input_image", "image_url":image}]}}
with open(folder + "/rollout-" + thread + ".jsonl", "w") as f: print(json.dumps(event), file=f)
made = os.path.expanduser("~/.codex/generated_images/" + thread)
os.makedirs(made, exist_ok=True)
with open(made + "/picture.png", "wb") as f: f.write(base64.b64decode(image.split(",")[1]))
say({"type":"item.completed", "item":{"id":"tool", "type":"mcp_tool_call", "result":{"content":[{"type":"input_image", "image_url":image}]}}})
say({"type":"item.completed", "item":{"id":"reply", "type":"agent_message", "text":"Here is the screenshot. ![again](" + made + "/picture.png)"}})
say({"type":"turn.completed"})
''')
    body = {"sessionId":"aaaaaaaa-picture", "prompt":"show a screenshot", "model":model, "permission":"auto", "folder":home, "client":"phone"}
    token = open(home + "/.monoclone-server/token").read().strip()
    request = urllib.request.Request("http://127.0.0.1:18797/api/chat", json.dumps(body).encode(), {"Authorization":"Bearer " + token})
    with urllib.request.urlopen(request, timeout=20) as response:
        events = [json.loads(line[5:]) for line in response if line.startswith(b"data:")]
    import re
    text = "".join(e.get("v", "") for e in events if e.get("t") == "text")
    names = re.findall(r"mc-image:([0-9a-f]{32}\.png)", text)
    assert len(names) == 1, events
    request = urllib.request.Request("http://127.0.0.1:18797/api/images/file/" + names[0], headers={"Authorization":"Bearer " + token})
    with urllib.request.urlopen(request) as response: assert response.read().startswith(b"\x89PNG")
    assert names[0] in full("/api/sessions/aaaaaaaa-picture")["messages"][-1]["text"]
    print("server tests ok")
finally:
    srv.terminate()
