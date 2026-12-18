"""What the desktop screen on your server needs beyond the phone's API: files, changes, the agent team,
write approval, a terminal and one-click sign-in. `S` is the running server module.
Everything requires the bearer token; the terminal and sign-in also require a request from this computer."""
import difflib, json, os, re, secrets, subprocess, threading, time, urllib.parse, uuid

HOME = os.path.expanduser("~")
BASE = os.path.join(HOME, ".monoclone-server")
TICKET = os.path.join(BASE, "desktop-ticket")
TEAM = os.path.join(BASE, "team.json")
SKIP = {".git", ".build", "node_modules", "build", "dist", "DerivedData", ".venv", "venv", "__pycache__", "Pods", ".next", "Library", ".Trash", "target", ".cache", ".local"}
LIMIT = 4000

def secret(name):
    n = name.lower()
    return n == ".env" or n.startswith(".env.") or n in ("auth.json", ".credentials.json", "credentials.json", "token", ".netrc") or n.endswith((".pem", ".key"))
def private(path):
    return any(p in (".ssh", ".gnupg", ".claude", ".codex", ".monoclone-server") for p in path.split(os.sep)) or secret(os.path.basename(path))

def inside(folder, rel):
    """A path under the chat's folder, which itself must be under the home folder."""
    base = os.path.realpath(folder or HOME)
    full = os.path.realpath(os.path.join(base, rel or "."))
    if not (base + os.sep).startswith(os.path.realpath(HOME) + os.sep): raise ValueError("That folder is outside your home folder.")
    if full != base and not full.startswith(base + os.sep): raise ValueError("That path is outside the folder.")
    return full

def read_text(path, limit=200000):
    if private(path): return None, "Preview hidden for a private or credential file."
    if os.path.getsize(path) > limit: return None, "Larger than the 200 KB preview limit."
    with open(path, "rb") as f: data = f.read()
    if b"\0" in data: return None, "No text preview for a binary file."
    try: return data.decode("utf-8"), None
    except UnicodeDecodeError: return None, "No text preview for this file."

# ---------- files ----------
def list_dir(folder, rel, hidden):
    full = inside(folder, rel)
    out = []
    for name in os.listdir(full):
        if name.startswith(".") and not hidden: continue
        p = os.path.join(full, name)
        out.append({"name": name, "dir": os.path.isdir(p)})
    return sorted(out, key=lambda e: (not e["dir"], e["name"].lower()))[:1500]

# ---------- changes since a chat started, with or without Git ----------
snapshots = {}  # session id -> (folder, {path: (mtime, size, text)})
def walk(root):
    count = 0
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in SKIP]
        for fn in fns:
            full = os.path.join(dp, fn)
            if os.path.islink(full): continue
            try: st = os.stat(full)
            except OSError: continue
            count += 1
            if count > LIMIT: raise OverflowError
            yield os.path.relpath(full, root), full, st
def take_snapshot(sid, folder):
    if not folder or not os.path.isdir(folder): return
    root = os.path.realpath(folder)
    if root in (os.path.realpath(HOME), "/"): return
    if sid in snapshots and snapshots[sid][0] == root: return
    files, kept = {}, 0
    try:
        for rel, full, st in walk(root):
            text = None
            if st.st_size <= 200000 and kept < 20000000 and not private(rel):
                try: text, _ = read_text(full); kept += st.st_size
                except OSError: pass
            files[rel] = (st.st_mtime, st.st_size, text)
    except OverflowError: return
    snapshots[sid] = (root, files)
    while len(snapshots) > 12: snapshots.pop(next(iter(snapshots)))
def changes(sid):
    if sid not in snapshots: return None
    root, files = snapshots[sid]
    out, seen = [], set()
    try:
        for rel, full, st in walk(root):
            seen.add(rel)
            before = files.get(rel)
            if before is None: out.append({"path": rel, "kind": "A"})
            elif (before[0], before[1]) != (st.st_mtime, st.st_size):
                if before[2] is not None and before[1] == st.st_size and read_text(full)[0] == before[2]: continue
                out.append({"path": rel, "kind": "M"})
    except OverflowError: pass
    out += [{"path": p, "kind": "D"} for p in files if p not in seen and not os.path.exists(os.path.join(root, p))]
    return sorted(out, key=lambda c: c["path"])
def diff(sid, path):
    if sid not in snapshots: return "No earlier copy to compare with."
    root, files = snapshots[sid]
    if private(path): return "Preview hidden for a private or credential file."
    before = files.get(path, (0, 0, ""))[2]
    full = inside(root, path)
    after, why = read_text(full) if os.path.exists(full) else ("", None)
    if why: return why
    if before is None: return "The earlier text was not kept (large or binary file)."
    lines = list(difflib.unified_diff(before.splitlines(), after.splitlines(), lineterm="", n=3))
    return "\n".join(lines[2:]) or "No difference in the text."

def git(folder, args):
    r = subprocess.run(["git", "-c", "core.fsmonitor=false", "-C", folder] + args, capture_output=True, text=True, timeout=20, env=dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_PAGER="cat", LC_ALL="C"))
    return r.returncode, r.stdout[:2000000]
def git_changes(folder):
    folder = inside(folder, ".")
    code, root = git(folder, ["rev-parse", "--show-toplevel"])
    if code: return {"error": "Not a Git project."}
    code, out = git(root.strip(), ["status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=all"])
    return {"root": root.strip(), "files": [{"path": l[3:].split(" -> ")[-1].strip('"'), "kind": "U" if l[:2] == "??" else l[:2].strip()[:1]} for l in out.splitlines()[:500] if len(l) > 3]}
def git_diff(folder, path):
    info = git_changes(folder)
    if "error" in info: return info["error"]
    if private(path): return "Preview hidden for a private or credential file."
    full = inside(info["root"], path)
    entry = next((f for f in info["files"] if f["path"] == path), None)
    if entry and entry["kind"] == "U" and os.path.isfile(full):
        text, why = read_text(full)
        return why or "\n".join("+" + l for l in text.splitlines())
    opts = ["--no-ext-diff", "--no-textconv", "--no-color", "--unified=3"]
    return (git(info["root"], ["diff", "--cached"] + opts + ["--", path])[1] + git(info["root"], ["diff"] + opts + ["--", path])[1]) or "No textual difference."

# ---------- approval for tools ----------
approvals = {}  # id -> (event, answer holder, job)
approval_lock = threading.Lock()
def ask_approval(job, path, content, title=None):
    """Emit a review on the chat stream and accept one decision."""
    with job.review_lock:
        if job.stop or job.done: return False
        aid = uuid.uuid4().hex
        event, answer = threading.Event(), {"ok": False}
        with approval_lock:
            approvals[aid] = (event, answer, job)
        job.on_stop(event.set)
        review = {"t": "approve", "id": aid, "path": path, "content": content}
        if title: review["title"] = title
        job.emit(review)
        event.wait(600)
        with approval_lock:
            approvals.pop(aid, None)
        job.emit({"t": "approved", "id": aid})
        return answer["ok"] and not job.stop

def approve(aid, ok):
    with approval_lock:
        pending = approvals.pop(aid, None) if isinstance(aid, str) else None
        if pending is None: return False
        event, answer, job = pending
        answer["ok"] = ok is True
        event.set()
        return True

# ---------- agent team ----------
def load_team():
    try:
        with open(TEAM) as f: return json.load(f)
    except Exception: return []
def save_team(members):
    clean = []
    for m in members[:12]:
        if m.get("role") in ("orchestrator", "worker", "checker") and isinstance(m.get("model"), dict):
            clean.append({"id": str(m.get("id") or uuid.uuid4())[:40], "name": str(m.get("name", ""))[:60], "role": m["role"], "model": m["model"], "job": str(m.get("job", ""))[:2000]})
    with open(TEAM + ".tmp", "w") as f: json.dump(clean, f)
    os.replace(TEAM + ".tmp", TEAM)
    return clean
def parse_plan(reply):
    try: tasks = json.loads(reply[reply.index("{"):reply.rindex("}") + 1])["tasks"]
    except Exception: return {}
    return {t["name"]: t["task"] for t in tasks if isinstance(t, dict) and t.get("name") and t.get("task")}

def run_member(S, job, member, prompt, permission, body, folder):
    """One member's turn, using the same runners as a normal chat but without saving it as one."""
    sub = S.Job(job.sid)
    sub.review_lock = job.review_lock
    mid = member["id"]
    def forward(ev):
        if ev["t"] == "text": job.emit({"t": "team", "id": mid, "add": ev["v"]})
        elif ev["t"] == "act": job.emit({"t": "team", "id": mid, "action": ("%s %s" % (ev["a"].get("title", ""), ev["a"].get("detail", "")))[:90]})
        elif ev["t"] == "approve" or ev["t"] == "approved": job.emit(ev)
    sub.emit = forward
    job.on_stop(sub.cancel)
    sess = {"id": job.sid, "model": member["model"], "folder": folder, "messages": [{"role": "user", "text": prompt}]}
    acc = S.Acc(sub, sess, True)
    turn = {"permission": permission, "effort": body.get("effort"), "prompt": prompt, "incognito": body.get("incognito"), "think": body.get("think"), "canApprove": body.get("canApprove")}
    provider = member["model"]["provider"]
    try:
        if provider in ("claude", "codex"): code = S.run_cli(sub, acc, sess, turn, prompt, "", folder)
        elif provider == "ollama": code = S.run_ollama(sub, acc, sess, turn, "", folder)
        else: code = S.run_openrouter(sub, acc, sess, turn, "", folder)
    except Exception as e:
        acc.text("\nError: %s" % e); code = 1
    return code == 0, acc.msg["text"].strip()

def run_team(S, body):
    members = load_team(); goal = (body.get("goal") or "").strip()
    workers = [m for m in members if m["role"] == "worker"]
    if not goal: raise ValueError("Type the goal first.")
    if not workers: raise ValueError("Add at least one worker.")
    sid = body["sessionId"]
    existing = S.jobs.get(sid)
    if existing and not existing.done: raise ValueError("This chat is busy.")
    incognito = bool(body.get("incognito"))
    sess = (body.get("session") if incognito else S.load_session(sid)) or {"id": sid, "messages": []}
    for k in ("folder", "model"):
        if body.get(k): sess[k] = body[k]
    sess.setdefault("model", workers[0]["model"]); sess.setdefault("created", S.now_ms())
    if not sess.get("title") or sess["title"] in ("New session", "Incognito"): sess["title"] = goal[:48]
    sess["messages"].append({"id": str(uuid.uuid4()), "role": "user", "text": "Team goal: " + goal, "created": S.now_ms(), "done": True})
    job = S.Job(sid); S.jobs[sid] = job; acc = S.Acc(job, sess, incognito); acc.flush(True)
    folder = S.resolve_folder(sess.get("folder") or HOME)
    permission = body.get("permission", "readOnly")
    def work():
        reports, code = [], 0
        take_snapshot(sid, folder)
        def step(m, prompt, allowed):
            if job.stop: return False, ""
            job.emit({"t": "team", "id": m["id"], "state": "working"})
            ok, reply = run_member(S, job, m, prompt, allowed, body, folder)
            job.emit({"t": "team", "id": m["id"], "state": "stopped" if job.stop else "done" if ok else "failed"})
            return ok, reply
        try:
            for m in members: job.emit({"t": "team", "id": m["id"], "state": "waiting"})
            plan = {}
            lead = next((m for m in members if m["role"] == "orchestrator"), None)
            if lead:
                ok, reply = step(lead, "You lead a team of agents working in the same project folder. %s\n\nGoal: %s\n\nWorkers:\n%s\n\nDo not change any files. Reply with only JSON: {\"tasks\":[{\"name\":\"<worker name>\",\"task\":\"<what that worker should do>\"}]}"
                                 % (lead["job"], goal, "\n".join("- %s: %s" % (w["name"], w["job"] or "general work") for w in workers)), "readOnly")
                if ok: plan = parse_plan(reply)
            for w in workers:
                if job.stop: break
                part = plan.get(w["name"]) or w["job"] or goal
                job.emit({"t": "team", "id": w["id"], "task": part})
                before = "\n\nWhat earlier workers reported:\n" + "\n\n".join(reports)[-6000:] if reports else ""
                _, reply = step(w, "Team goal: %s\n\nYour part: %s%s\n\nDo your part in this project folder, then report briefly what you did." % (goal, part, before), permission)
                if not job.stop: reports.append("**%s**\n\n%s" % (w["name"], reply)); acc.text(reports[-1] + "\n\n")
            for c in [m for m in members if m["role"] == "checker"]:
                if job.stop: break
                _, reply = step(c, "Team goal: %s\n\nWorker reports:\n%s\n\nYour job: %s\nInspect the actual files. Do not change anything. List real problems, or say it looks right." % (goal, "\n\n".join(reports)[-8000:], c["job"] or "Check the work."), "readOnly")
                if not job.stop: reports.append("**%s**\n\n%s" % (c["name"], reply)); acc.text(reports[-1] + "\n\n")
        except Exception as e:
            acc.text("\nServer error: %s" % e); code = 1
        acc.end(); job.finish(code)
        if not incognito: S.retitle_bg(sid)
    threading.Thread(target=work, daemon=True).start()
    return job

# ---------- this computer only ----------
def local(handler):
    """True for a browser on this computer talking to this computer (the Host check stops DNS rebinding)."""
    host = (handler.headers.get("Host") or "").rsplit(":", 1)[0]
    return handler.client_address[0] == "127.0.0.1" and host in ("127.0.0.1", "localhost")
def login(ticket):
    """Trades the launcher's one-time ticket for the token."""
    try:
        if time.time() - os.path.getmtime(TICKET) > 90: return False
        with open(TICKET) as f: wanted = f.read().strip()
    except OSError: return False
    if not wanted or not secrets.compare_digest(ticket or "", wanted): return False
    os.remove(TICKET)
    return True
def run_terminal(command, folder):
    folder = folder if folder and os.path.isdir(folder) else HOME
    try: r = subprocess.run(["bash", "-lc", command], cwd=folder, capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired: return "Stopped after 120 seconds."
    return (r.stdout + r.stderr)[-20000:] + ("" if r.returncode == 0 else "\n(exit %d)" % r.returncode)

# ---------- routes ----------
def route(S, h, method, u, q):
    """Handles /api/desktop/*. Returns after sending a reply."""
    arg = lambda k: urllib.parse.unquote(q.get(k, ""))
    folder = S.resolve_folder(arg("folder") or HOME)
    try:
        if u == "/api/desktop/info": return h.send(200, {"home": HOME, "local": local(h)})
        if u == "/api/desktop/files": return h.send(200, list_dir(folder, arg("path"), q.get("hidden") == "1"))
        if u == "/api/desktop/file":
            text, why = read_text(inside(folder, arg("path")))
            return h.send(200, {"text": text, "why": why})
        if u == "/api/desktop/changes": return h.send(200, {"files": changes(arg("session"))})
        if u == "/api/desktop/diff": return h.send(200, {"diff": diff(arg("session"), arg("path"))})
        if u == "/api/desktop/git": return h.send(200, git_changes(folder))
        if u == "/api/desktop/gitdiff": return h.send(200, {"diff": git_diff(folder, arg("path"))})
        if u == "/api/desktop/team":
            return h.send(200, save_team(h.body().get("members", [])) if method == "PUT" else load_team())
        if u == "/api/desktop/team/run" and method == "POST": return h.stream(run_team(S, h.body()), 0)
        if u == "/api/desktop/approve" and method == "POST":
            b = h.body()
            if not approve(b.get("id"), b.get("ok")): return h.send(409, {"error": "This approval has already been answered or expired."})
            return h.send(200, {"ok": True})
        if u == "/api/desktop/terminal" and method == "POST":
            if not local(h): return h.send(403, {"error": "The terminal only works on your server itself."})
            b = h.body(); return h.send(200, {"output": run_terminal(str(b.get("command", "")), S.resolve_folder(b.get("folder") or HOME))})
    except (ValueError, RuntimeError, OSError, subprocess.SubprocessError) as e:
        return h.send(400, {"error": str(e)})
    h.send(404, {"error": "not found"})
