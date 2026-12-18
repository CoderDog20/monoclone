"""Project lead chats on the server: the same pattern as the Mac app's Orchestrator.swift.

The lead chat writes ```delegate blocks. When its reply ends, the workers run here (Claude via `claude -p`,
Codex via `codex exec`, both built by the host's cli_command), in parallel, in the project folder. Their reports
go back to the lead as a new user turn, up to MAX_ROUNDS rounds per user message.
Workers and report turns inherit the permission resolved for the lead turn. Briefs cannot override it.
The host is the server module; it is passed in so this file never imports server.py.
"""
import json
import os
import subprocess
import tempfile
import threading
import time
import uuid

MAX_PER_TURN = 4
MAX_ROUNDS = 3
WORKER_TIMEOUT = 1800  # seconds per worker
OUTPUT_KEEP = 6000
WORKERS = {"claude-jonathan": "Claude (Jonathan login)", "claude-father": "Claude (father login)", "codex": "Codex"}
STATES = ("queued", "running", "done", "failed", "stopped")


def now_ms(): return int(time.time() * 1000)


def is_lead(sess, project):
    """A lead chat: the project's leadChat id (lowercase) is this session and the session says it belongs to the project."""
    if not project or project.get("deleted") or not project.get("leadChat") or sess.get("incognito"): return False
    return str(sess.get("id", "")).lower() == str(project["leadChat"]).lower() and sess.get("projectId") == project.get("id")


def lead_project(sess, projects):
    pid = sess.get("projectId")
    found = next((p for p in projects or [] if isinstance(p, dict) and p.get("id") == pid), None) if pid else None
    return found if is_lead(sess, found) else None


def parse(reply):
    """Every ```delegate block in a lead reply, as JSON: worker, name, objective, output, tools, boundaries."""
    out, rest = [], reply or ""
    while True:
        i = rest.find("```delegate")
        if i < 0: break
        after = rest[i + len("```delegate"):]
        j = after.find("```")
        if j < 0: break
        body, rest = after[:j], after[j + 3:]
        a, b = body.find("{"), body.rfind("}")
        if a < 0 or b <= a: continue
        try: data = json.loads(body[a:b + 1])
        except ValueError: continue
        if not isinstance(data, dict): continue
        text = lambda k: data.get(k) if isinstance(data.get(k), str) else ""
        objective = text("objective").strip()
        if not objective: continue
        worker = text("worker").lower()
        out.append({"worker": worker if worker in WORKERS else "claude-jonathan", "name": text("name") or "Worker %d" % (len(out) + 1),
                    "objective": objective, "output": text("output"), "tools": text("tools"), "boundaries": text("boundaries")})
        if len(out) == MAX_PER_TURN: break
    return out


def brief_text(b):
    return ("Objective: %s\n\nExpected output: %s\n" % (b["objective"], b["output"] or "A short summary of what you did and found.")
            + ("\nTools and sources: %s\n" % b["tools"] if b["tools"] else "")
            + ("\nBoundaries (what you must not touch, and what other workers cover): %s\n" % b["boundaries"] if b["boundaries"] else ""))


def lead_prompt(project):
    s = ('You are the lead of the project "%s". The user talks only to you, in plain words. You do not need to do all the work yourself.\n\n'
         "How you work:\n"
         "1. Understand the request. If it is small, tightly coupled or needs the whole picture, just do it yourself. Most coding is like this. Do not delegate for the sake of it.\n"
         "2. If it splits into parts that can run alone (research, independent files, a review, tests), delegate. One worker for a simple job, two to four for a big one, never more than %d at once.\n"
         "3. Workers start cold. They see none of this chat, only the brief you write, so put everything they need in it.\n"
         "4. Check what comes back before you tell the user it is done. Run or read the real result, and send a fix brief if it is wrong. You get at most %d delegation rounds per user message.\n"
         "5. Answer the user briefly: what changed, what you verified, what is still open.\n\n"
         "To delegate, put one fenced block per worker at the end of your reply (nothing after the blocks). The block holds JSON:\n\n"
         "```delegate\n"
         '{"worker": "claude-jonathan", "name": "short label", "objective": "what to achieve and why", "output": "exact shape of the report, e.g. a summary under 200 words plus changed files", "tools": "which files, folders or commands to use", "boundaries": "what not to touch and what the other workers cover"}\n'
         "```\n\n"
         'Workers: "claude-jonathan" and "claude-father" (Claude on either login, good for most coding and research), "codex" (a second opinion or a parallel build). '
         "Give each worker a different, non-overlapping job. Use a different worker for review than for the build. Workers inherit your permissions and cannot start workers. Each returns a short report; large results go in a file and the report names it.\n"
         "The project folder is %s. Do not push to GitHub, send anything off this computer, delete files you did not make, or open windows without the user's OK."
         ) % (project.get("name", ""), MAX_PER_TURN, MAX_ROUNDS, project.get("folder") or "the working folder")
    notes = (project.get("instructions") or "").strip()
    return s + ("\n\nProject notes from the user:\n" + notes if notes else "")


def worker_prompt(brief, project):
    notes = project.get("instructions") or ""
    return ('You are a worker on the project "%s", sent by the project lead. Do only what this brief asks, in the project folder. Do not delegate. '
            "End with a short report: what you did, files changed, anything you could not do.\n\n" % project.get("name", "")
            + brief_text(brief) + ("\nProject notes:\n" + notes if notes else ""))


def report(workers, round_no):
    head = ("Worker reports (round %d of %d). Check each against its objective and verify the real result before you answer the user. "
            "Send a fix brief if something is wrong.\n\n" % (round_no, MAX_ROUNDS))
    return head + "\n\n".join("### %s (%s) · %s\n%s" % (w["name"], WORKERS.get(w["worker"], w["worker"]), w["state"].capitalize(),
                                                          w["output"][-OUTPUT_KEEP:] if w["output"] else "No report.") for w in workers)


# ---------- running workers ----------
_lock = threading.Lock()
active = {}  # session id -> Delegation
rounds = {}  # session id -> delegation rounds used for the current user message


class Delegation:
    def __init__(self, host, sess, project, permission):
        self.permission = permission
        self.host, self.sess, self.project = host, sess, project
        self.lock = threading.Lock()
        self.procs, self.prompts = {}, {}
        self.cancelled = False
        self.saved_at = 0.0

    def publish(self, force=True):
        if not force and time.time() - self.saved_at < 1: return
        self.saved_at = time.time()
        with self.lock:
            self.sess["updated"] = now_ms()
            self.host.save_session(self.sess)

    def change(self, w, force=True, **kw):
        with self.lock:
            if w["state"] == "stopped" and "state" in kw: kw.pop("state")
            w.update(kw)
            if "output" in w: w["output"] = w["output"][-OUTPUT_KEEP:]
        self.publish(force)

    def model_for(self, kind):
        h = self.host
        if kind == "codex":
            return h.retire_codex_default({"id": "default", "name": "Codex", "provider": "codex"})
        lead = self.sess.get("model") or {}
        return lead if lead.get("provider") == "claude" else h.CLAUDE_MODELS[1]

    def run_one(self, w, folder):
        h = self.host
        if w["state"] == "stopped": return
        self.change(w, state="running", started=now_ms())
        model = self.model_for(w["worker"])
        claude = model["provider"] == "claude"
        prompt = self.prompts[w["id"]]
        # Both Claude logins use the account this server already has; the server knows no second one.
        args, env = h.cli_command(model, self.permission, self.sess.get("effort") or "medium", None, "", True, ())
        err = tempfile.TemporaryFile()
        try:
            p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err, cwd=folder if os.path.isdir(folder) else h.HOME,
                                 env=env, text=True, bufsize=1, start_new_session=True)
        except Exception as e:
            self.change(w, state="failed", output="Could not start %s: %s" % (model["provider"], e)); err.close(); return
        self.procs[w["id"]] = p
        timed_out = []
        def expire():
            timed_out.append(1); h.kill_group(p)
        timer = threading.Timer(WORKER_TIMEOUT, expire); timer.daemon = True; timer.start()
        try:
            if w["state"] == "stopped": h.kill_group(p)
            try:
                if claude:
                    p.stdin.write(json.dumps({"type": "user", "message": {"role": "user", "content": [{"type": "text", "text": prompt}]}}) + "\n")
                else:
                    p.stdin.write(prompt)
                p.stdin.flush()
                if not claude: p.stdin.close()
            except Exception: pass
            parts, failed, result = [], [False], [""]
            for line in p.stdout:
                try: j = json.loads(line)
                except ValueError: continue
                ty, action = j.get("type"), None
                if claude:
                    if ty == "assistant":
                        for b in (j.get("message") or {}).get("content") or []:
                            if not isinstance(b, dict): continue
                            if b.get("type") == "text" and b.get("text"): parts.append(b["text"])
                            elif b.get("type") == "tool_use":
                                inp = b.get("input") or {}
                                detail = next((inp[k] for k in ("command", "file_path", "path", "pattern", "url") if isinstance(inp.get(k), str)), "")
                                action = (b.get("name", "tool") + " " + detail[:80]).strip()
                    elif ty == "result":
                        result[0] = j.get("result") if isinstance(j.get("result"), str) else ""
                        if j.get("is_error"): failed[0] = True
                else:
                    it = j.get("item") if isinstance(j.get("item"), dict) else {}
                    if ty == "item.completed" and it.get("type") == "agent_message": parts.append(it.get("text") or "")
                    elif it.get("type") == "command_execution": action = "Run " + str(it.get("command", ""))[:80]
                    elif it.get("type") == "file_change": action = "Change files"
                    elif ty in ("error", "turn.failed"):
                        failed[0] = True; parts.append("Error: " + str(j.get("message") or j.get("error") or "Agent failed"))
                shown = "\n\n".join(x.strip() for x in parts if x and x.strip())
                self.change(w, False, output=shown, **({"action": action} if action else {}))
            code = p.wait()
        finally:
            timer.cancel()
            p.stdout.close()
            try: p.stdin.close()
            except OSError: pass
            self.procs.pop(w["id"], None)
        shown = "\n\n".join(x.strip() for x in parts if x and x.strip()) or result[0].strip()
        if timed_out: shown += "\n\nTimed out after %d seconds." % WORKER_TIMEOUT
        if code and not shown:
            err.seek(max(0, err.tell() - 4000)); shown = err.read().decode("utf-8", "replace").strip()
        err.close()
        self.change(w, state="done" if code == 0 and not failed[0] and not timed_out else "failed", output=shown, action="")

    def stop(self):
        self.cancelled = True
        with self.lock:
            for w in self.sess.get("workers", []):
                if w["state"] in ("queued", "running"): w["state"] = "stopped"
            procs = list(self.procs.values())
        for p in procs: self.host.kill_group(p)
        self.publish()


def start_workers(host, sess, project, briefs, folder, permission):
    """Creates the worker rows (published in sess["workers"]) and runs them in parallel. Returns the Delegation."""
    d = Delegation(host, sess, project, permission)
    rows = [{"id": str(uuid.uuid4()), "name": b["name"], "worker": b["worker"], "state": "queued", "started": now_ms(), "action": "",
             "brief": brief_text(b), "output": ""} for b in briefs]
    for w, b in zip(rows, briefs): d.prompts[w["id"]] = worker_prompt(b, project)
    sess["workers"] = rows
    d.publish()
    d.threads = [threading.Thread(target=d.run_one, args=(w, folder), daemon=True) for w in rows]
    for t in d.threads: t.start()
    return d


def stop_workers(sid):
    with _lock: d = active.get(sid)
    if d: d.stop()
    return bool(d)


def has_workers(sid):
    with _lock: return sid in active


def new_message(sid):
    """A message typed by the user starts a fresh delegation budget."""
    rounds[sid] = 0


def after_reply(host, sid, sess, body, project):
    """Called by the host when a lead reply has ended. Runs the requested workers, then sends their reports to the lead."""
    msgs = sess.get("messages") or []
    reply = msgs[-1] if msgs else None
    if not reply or reply.get("role") != "agent" or not reply.get("text"): return False
    briefs = parse(reply["text"])
    if not briefs: return False
    n = rounds.get(sid, 0) + 1
    if n > MAX_ROUNDS:
        reply["text"] += "\n\nDelegation limit reached for this message (%d rounds). Ask again to continue." % MAX_ROUNDS
        sess["updated"] = now_ms(); host.save_session(sess); return False
    rounds[sid] = n
    folder = host.resolve_folder(project.get("folder") or sess.get("folder") or host.HOME)
    with _lock:
        if sid in active: return False
        d = start_workers(host, sess, project, briefs, folder, body["permission"])
        active[sid] = d
    for t in d.threads: t.join()
    with _lock: active.pop(sid, None)
    d.publish()
    if d.cancelled or any(w["state"] == "stopped" for w in sess["workers"]): return False
    job, error = host.start_chat({"sessionId": sid, "prompt": report(sess["workers"], n), "autoReport": True, "model": sess.get("model"),
                                  "permission": d.permission, "effort": body.get("effort"), "client": body.get("client")})
    return job is not None
