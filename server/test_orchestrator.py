"""Project lead chats on the server, with stand-in CLIs (no real model calls)."""
from contextlib import ExitStack
import json
import os
import pathlib
import tempfile
import time
import unittest
from unittest.mock import patch

import orchestrator
import server

SID = "AAAAAAAA-2222-3333-4444-555555555555"
BLOCK = '```delegate\n{"worker": "%s", "name": "%s", "objective": "Do %s", "output": "short", "tools": "", "boundaries": "none"}\n```\n'
PROJECT = {"id": "p1", "name": "Demo", "instructions": "Be careful.", "folder": "", "leadChat": SID.lower(), "created": 1, "updated": 1}

PROGRAM = r'''
import json, sys, os, time
raw = sys.stdin.readline() if "claude" in os.path.basename(__file__) else sys.stdin.read()
def say(t):
    if "claude" in os.path.basename(__file__): print(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": t}]}}), flush=True)
    else: print(json.dumps({"type": "item.completed", "item": {"type": "agent_message", "text": t}}), flush=True)
if "You are a worker" in raw:
    if "SLOW" in raw: time.sleep(30)
    if "BOOM" in raw: say("partial"); sys.exit(3)
    say("report from " + os.path.basename(__file__) + " cwd=" + os.path.basename(os.getcwd()))
elif "Worker reports" in raw:
    say("All verified.")
else:
    say("Working on it.\n" + %s)
print(json.dumps({"type": "result" if "claude" in os.path.basename(__file__) else "turn.completed"}))
'''


class OrchestratorTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack(); self.addCleanup(stack.close)
        home = stack.enter_context(tempfile.TemporaryDirectory())
        self.home = pathlib.Path(home)
        (self.home / "proj").mkdir()
        self.project = dict(PROJECT, folder=str(self.home / "proj"))
        self.prefs = {"prompts": {}, "projects": [self.project]}
        stack.enter_context(patch.multiple(server, HOME=home, DATA=home, jobs={}, load_prefs=lambda: self.prefs,
                                         retitle_bg=lambda _: None, codex_usage=lambda: {}, codex_models=lambda: []))
        stack.enter_context(patch.object(server.desktop, "take_snapshot"))
        stack.enter_context(patch.object(server.images, "codex_pictures", return_value=[]))
        stack.enter_context(patch.object(server.images, "codex_tool_pictures", return_value=[]))
        stack.enter_context(patch.object(server, "cli_command", side_effect=self.command))
        self.perms = []
        orchestrator.rounds.clear(); orchestrator.active.clear()
        self.model = server.CLAUDE_MODELS[1]
        self.write("%r" % (BLOCK % ("claude-jonathan", "Builder", "build") + BLOCK % ("codex", "Checker", "check")))

    def write(self, lead_expr):
        src = PROGRAM % lead_expr
        for name in ("claude", "codex"):
            (self.home / name).mkdir(exist_ok=True)
            (self.home / name / ("claude" if name == "claude" else "codex")).write_text(src)

    def command(self, model, permission, *args):
        self.perms.append((model["provider"], permission))
        return ["/usr/bin/python3", str(self.home / model["provider"] / model["provider"])], dict(os.environ)

    def wait(self, cond, seconds=8):
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            if cond(): return True
            time.sleep(0.02)
        return False

    def send(self, prompt="Build it", **extra):
        job, error = server.start_chat({"sessionId": SID, "prompt": prompt, "model": self.model, "projectId": "p1", "permission": "readOnly",
                                        "folder": str(self.home / "proj"), **extra})
        self.assertIsNone(error)
        return job

    def settled(self):
        s = server.load_session(SID)
        return bool(s) and not orchestrator.has_workers(SID) and server.jobs[SID].done and not s.get("working") and \
            s["messages"][-1]["role"] == "agent" and "All verified" in s["messages"][-1]["text"]

    def test_lead_initial_subscription_switch(self):
        self.write("''")
        model = {"provider": "codex", "id": "chosen", "name": "Codex"}
        with patch.object(server, "preferred_subscription", return_value=model):
            job = self.send(autoroute=False, jev=True)
            self.assertTrue(self.wait(lambda: job.done))
            self.assertEqual(job.setup, ("codex", "chosen", "readOnly"))
            self.assertEqual(self.perms, [("codex", "readOnly")])

    def test_plan_steer_cannot_enter_full_access_lead(self):
        from types import SimpleNamespace
        job = server.Job(SID)
        server.jobs[SID] = job
        job.project_lead = True
        job.steer = job.enqueue
        job.setup = ("claude", self.model["id"], "full")
        body = dict(sessionId=SID, text="inspect", model=self.model, permission="full", planMode=True)
        request = SimpleNamespace(path="/api/steer", authed=lambda: True, body=lambda: body,
                                  send=lambda status, result: (status, result))
        self.assertEqual(server.H.route(request, "POST"), (200, {"ok": False}))
        self.assertEqual(job.inbox, [])
        body.pop("planMode")
        body.pop("permission")
        self.assertEqual(server.H.route(request, "POST"), (200, {"ok": True}))
        job.inbox.clear()
        job.setup = ("claude", self.model["id"], "autoEdits")
        self.assertEqual(server.H.route(request, "POST"), (200, {"ok": False}))
        body.update(planMode=True, permission="full")
        job.planning = True
        job.setup = ("claude", self.model["id"], "readOnly")
        self.assertEqual(server.H.route(request, "POST"), (200, {"ok": True}))
        self.assertEqual(job.inbox, ["inspect"])

    def test_plan_lead_uses_read_only_after_routing_and_never_delegates(self):
        model = {"provider": "codex", "id": "chosen", "name": "Codex"}
        with patch.object(server, "preferred_subscription", return_value=model):
            job = self.send(planMode=True, permission="full", title="Build it", autoroute=True)
            self.assertTrue(self.wait(lambda: job.done))
        saved = server.load_session(SID)
        self.assertEqual(saved["title"], "Demo")
        self.assertEqual(self.perms, [("codex", "readOnly")])
        self.assertEqual(job.setup, ("codex", "chosen", "readOnly"))
        self.assertTrue(saved["messages"][-1]["planMode"])
        self.assertIn("Plan mode is active", saved["messages"][0]["systemPrompt"])
        self.assertNotIn("workers", saved)

    def test_parse(self):
        text = "x\n" + BLOCK % ("codex", "A", "a") + BLOCK % ("nobody", "", "b") + "```delegate\nnot json\n```\n```delegate\n{\"objective\": \"  \"}\n```\n" + BLOCK % ("claude-father", "C", "c") * 4
        got = orchestrator.parse(text)
        self.assertEqual([b["worker"] for b in got], ["codex", "claude-jonathan", "claude-father", "claude-father"])
        self.assertEqual(got[1]["name"], "Worker 2")
        self.assertEqual(len(got), 4)

    def test_prompt_only_for_lead_chat(self):
        note = server.project_note({"id": SID, "projectId": "p1"})
        self.assertIn("You are the lead of the project \"Demo\"", note)
        self.assertIn("never more than 4 at once", note)
        self.assertIn("at most 3 delegation rounds", note)
        self.assertIn("Be careful.", note)
        other = server.project_note({"id": "bbbbbbbb-0000", "projectId": "p1"})
        self.assertEqual(other, 'This chat is part of the project "Demo". Project instructions:\nBe careful.')
        self.assertEqual(server.project_note({"id": SID, "projectId": "p1", "incognito": True}), "")

    def test_full_round_trip(self):
        self.send()
        self.assertTrue(self.wait(self.settled))
        s = server.load_session(SID)
        self.assertEqual([m["role"] for m in s["messages"]], ["user", "agent", "user", "agent"])
        self.assertTrue(s["messages"][2]["text"].startswith("Worker reports (round 1 of 3)"))
        self.assertIn("### Builder (Claude (Jonathan login)) · Done", s["messages"][2]["text"])
        self.assertIn("report from codex cwd=proj", s["messages"][2]["text"])
        ws = s["workers"]
        self.assertEqual([w["state"] for w in ws], ["done", "done"])
        self.assertEqual(set(ws[0]), {"id", "name", "worker", "state", "started", "action", "brief", "output"})
        self.assertIn("Objective: Do build", ws[0]["brief"])
        self.assertIn("report from claude cwd=proj", ws[0]["output"])
        self.assertEqual([p for _, p in self.perms], ["readOnly"] * 4)

    def test_worker_and_report_permissions(self):
        self.write("%r" % (BLOCK % ("codex", "Checker", "check")).replace('"objective":', '"permission":"full","objective":'))
        for mode in ("autoEdits", "supervised", "auto", "full", None, "unknown"):
            with self.subTest(mode=mode):
                server.save_session(dict(id=SID, messages=[]))
                self.perms.clear()
                body = dict(sessionId=SID, prompt="check", model=self.model, projectId="p1")
                if mode is not None: body["permission"] = mode
                job, error = server.start_chat(body)
                self.assertIsNone(error)
                self.assertTrue(self.wait(self.settled))
                expected = "readOnly" if mode == "unknown" else mode or "full"
                self.assertEqual(job.setup[2], expected)
                self.assertEqual(self.perms, [("claude", expected), ("codex", expected), ("claude", expected)])

    def test_restart_and_continue_preserve_lead_permission(self):
        self.write("''")
        session = dict(id=SID, projectId="p1", model=self.model, working=False,
                       workers=[{"state": "running"}, {"state": "queued"}, {"state": "done"}],
                       messages=[dict(role="user", text="inspect", id="u"),
                                 dict(role="agent", text="partial", id="a", activities=[], requestedPermission="autoEdits",
                                      continuation={"tried": ["claude"]})])
        server.save_session(session)
        server.clear_stale_working()
        self.assertEqual([w["state"] for w in server.load_session(SID)["workers"]], ["stopped", "stopped", "done"])
        job, error = server.start_chat(dict(sessionId=SID, continueReply="a"))
        self.assertIsNone(error)
        self.assertTrue(self.wait(lambda: job.done))
        self.assertEqual(self.perms, [("codex", "autoEdits")])

    def test_lead_quota_handoff_keeps_permission(self):
        def run(job, acc, sess, body, *args):
            self.perms.append((sess["model"]["provider"], body["permission"]))
            job.subscription_limited = len(self.perms) == 1
            return int(job.subscription_limited)
        with patch.object(server, "run_cli", side_effect=run), patch.object(server, "preferred_subscription", return_value=None):
            job = self.send(permission="autoEdits")
            self.assertTrue(self.wait(lambda: job.done))
        self.assertEqual(self.perms, [("claude", "autoEdits"), ("codex", "autoEdits")])
        self.assertEqual(job.setup[2], "autoEdits")

    def test_round_limit(self):
        self.write("%r" % (BLOCK % ("claude-jonathan", "Loop", "loop")))
        # Reports never end the loop: the lead always delegates again.
        src = (self.home / "claude" / "claude").read_text().replace('say("All verified.")', 'say("again\\n" + %r)' % (BLOCK % ("claude-jonathan", "Loop", "loop")))
        (self.home / "claude" / "claude").write_text(src)
        self.send()
        self.assertTrue(self.wait(lambda: server.load_session(SID) and "Delegation limit reached" in server.load_session(SID)["messages"][-1]["text"]))
        s = server.load_session(SID)
        self.assertEqual(len([m for m in s["messages"] if m["text"].startswith("Worker reports")]), 3)

    def test_failed_worker_and_non_lead_chat(self):
        self.write("%r" % (BLOCK % ("claude-jonathan", "Bad", "BOOM")))
        self.send()
        self.assertTrue(self.wait(self.settled))
        s = server.load_session(SID)
        self.assertEqual(s["workers"][0]["state"], "failed")
        self.assertIn("partial", s["workers"][0]["output"])
        self.assertIn("Failed", s["messages"][2]["text"])
        # A normal chat of the same project never delegates.
        job, _ = server.start_chat({"sessionId": "bbbbbbbb-0000-1111", "prompt": "hi", "model": self.model, "projectId": "p1", "permission": "readOnly"})
        self.assertTrue(self.wait(lambda: job.done))
        self.assertNotIn("workers", server.load_session("bbbbbbbb-0000-1111"))
        self.assertEqual(server.jobs["bbbbbbbb-0000-1111"].setup[2], "readOnly")

    def test_stop_workers(self):
        self.write("%r" % (BLOCK % ("claude-jonathan", "Slow", "SLOW") + BLOCK % ("codex", "Slow2", "SLOW")))
        self.send()
        self.assertTrue(self.wait(lambda: orchestrator.has_workers(SID) and all(w["state"] == "running" for w in server.load_session(SID).get("workers", [{"state": ""}]))))
        self.assertEqual(server.start_chat({"sessionId": SID, "prompt": "more", "model": self.model})[1], "busy")
        self.assertTrue(orchestrator.stop_workers(SID))
        self.assertTrue(self.wait(lambda: not orchestrator.has_workers(SID)))
        time.sleep(0.2)
        s = server.load_session(SID)
        self.assertEqual({w["state"] for w in s["workers"]}, {"stopped"})
        self.assertEqual(len(s["messages"]), 2)  # no report was sent to the lead
        self.assertFalse(orchestrator.stop_workers(SID))

    def test_timeout(self):
        self.write("%r" % (BLOCK % ("codex", "Slow", "SLOW")))
        with patch.object(orchestrator, "WORKER_TIMEOUT", 0.5):
            self.send()
            self.assertTrue(self.wait(self.settled))
        w = server.load_session(SID)["workers"][0]
        self.assertEqual(w["state"], "failed")
        self.assertIn("Timed out", w["output"])


if __name__ == "__main__":
    unittest.main()
