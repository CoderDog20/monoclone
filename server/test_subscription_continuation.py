"""Exercise the subscription handoff with real CLI subprocesses and temporary chat storage."""
from contextlib import ExitStack
import json
import os
import pathlib
import tempfile
import time
import unittest
from unittest.mock import patch

import server


class SubscriptionContinuationTests(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        home = stack.enter_context(tempfile.TemporaryDirectory())
        self.home = pathlib.Path(home)
        stack.enter_context(patch.multiple(server, HOME=home, DATA=home, jobs={},
                                         load_prefs=lambda: {"prompts": {}},
                                         retitle_bg=lambda _: None, codex_usage=lambda: {},
                                         codex_models=lambda: []))
        stack.enter_context(patch.object(server.desktop, "take_snapshot"))
        stack.enter_context(patch.object(server.images, "codex_pictures", return_value=[]))
        stack.enter_context(patch.object(server.images, "codex_tool_pictures", return_value=[]))
        stack.enter_context(patch.object(server, "cli_command", side_effect=self.command))
        self.sid = "11111111-2222-3333-4444-555555555555"
        self.claude = server.CLAUDE_MODELS[0]

    def command(self, model, *args):
        program = self.home / model["provider"]
        return ["/usr/bin/python3", str(program)], dict(os.environ)

    def launch(self, body):
        job, error = server.start_chat({"sessionId": self.sid, **body})
        self.assertIsNone(error)
        until = time.monotonic() + 4
        while not job.done and time.monotonic() < until:
            time.sleep(0.01)
        self.assertTrue(job.done)
        return server.load_session(self.sid)

    def write_providers(self, claude):
        (self.home / "claude").write_text("import json, sys\nsys.stdin.readline()\n" + claude)
        (self.home / "codex").write_text(
            "import json, sys\n"
            "assert 'Continue the existing request' in sys.stdin.read()\n"
            "print(json.dumps({'type':'item.completed','item':{'type':'agent_message','text':'Completed with Codex'}}))\n"
            "print(json.dumps({'type':'turn.completed'}))\n"
        )

    def test_openrouter_requires_terminal_marker(self):
        import io
        (self.home / "openrouter.key").write_text("fixture")
        data = b'data: {"choices":[{"delta":{"content":"partial"}}]}\n'
        for terminal in (False, True):
            stream = io.BytesIO(data + (b"data: [DONE]\n" if terminal else b""))
            with patch.multiple(server, BASE=str(self.home), openrouter_credits=lambda *a: None,
                                openrouter_models=lambda: []), patch.object(server.urllib.request, "urlopen", return_value=stream):
                session = self.launch({"prompt": "hello", "model": {"id": "fixture", "provider": "openrouter"}})
            reply = session["messages"][-1]
            self.assertEqual(reply["text"], "partial")
            self.assertEqual(reply["done"], terminal)
            self.assertEqual(reply.get("interrupted", False), not terminal)

    def test_client_disconnect_does_not_finalize_a_running_job(self):
        from types import SimpleNamespace
        job = server.Job(self.sid)
        session = dict(id=self.sid, messages=[])
        acc = server.Acc(job, session, False)
        acc.text("partial")
        def disconnect(data):
            raise BrokenPipeError()
        request = SimpleNamespace(send_response=lambda *a: None, send_header=lambda *a: None,
                                  stream_type=lambda: "text/event-stream", end_headers=lambda: None,
                                  wfile=SimpleNamespace(write=disconnect))
        server.H.stream(request, job, 0)
        self.assertFalse(job.done)
        self.assertTrue(server.load_session(self.sid)["working"])
        self.assertFalse(server.load_session(self.sid)["messages"][-1]["done"])
        acc.text(" reply")
        acc.end()
        job.finish(0)
        self.assertTrue(server.load_session(self.sid)["messages"][-1]["done"])

    def test_cli_eof_keeps_partial_reply_unfinished(self):
        for model, event in [(self.claude, {"type": "assistant", "message": {"content": [{"text": "Partial"}]}}),
                             ({"provider": "codex", "id": "default"}, {"type": "item.completed", "item": {"type": "agent_message", "text": "Partial"}})]:
            (self.home / model["provider"]).write_text("print(%r)" % json.dumps(event))
            session = self.launch({"prompt": "hello", "model": model})
            reply = session["messages"][-1]
            self.assertEqual(reply["text"].strip(), "Partial")
            self.assertFalse(session["working"])
            self.assertFalse(reply["done"])
            self.assertTrue(reply["interrupted"])
            self.assertEqual(server.jobs[self.sid].events[-1]["t"], "interrupted")

    def test_restart_and_session_routing_cleanup(self):
        session = dict(id=self.sid, working=True, autoRoute=True, jev=True, autoroute=True,
                       messages=[dict(role="agent", done=False, text="partial", activities=[dict(status="running")])])
        server.write_json(server.spath(self.sid), session)
        self.assertFalse({"autoRoute", "jev", "autoroute"}.intersection(server.load_session(self.sid)))
        server.clear_stale_working()
        saved = server.load_session(self.sid)
        self.assertFalse(saved["working"])
        msg = saved["messages"][0]
        self.assertEqual(msg["text"], "partial")
        self.assertFalse(msg["done"])
        self.assertTrue(msg["interrupted"])
        self.assertEqual(msg["activities"][0]["status"], "interrupted")
        server.save_session(dict(saved, autoRoute=True, jev=True, autoroute=True))
        self.assertFalse({"autoRoute", "jev", "autoroute"}.intersection(server.read_json(server.spath(self.sid), {})))

    def test_automatic_handoff_from_stderr_without_newline(self):
        self.write_providers(
            "print(json.dumps({'type':'assistant','message':{'content':[{'text':'Partial work'}]}}))\n"
            "sys.stderr.write(\"You've hit your 5-hour limit\")\nsys.exit(1)\n"
        )
        prefs = {"prompts": {}, "projects": [{"id": "p", "name": "Demo", "leadChat": self.sid}]}
        with patch.object(server, "load_prefs", return_value=prefs):
            session = self.launch({"prompt": "Finish the task", "model": self.claude, "projectId": "p"})
        user, reply = session["messages"]
        self.assertEqual(user["text"], "Finish the task")
        self.assertEqual(session["model"]["provider"], "codex")
        self.assertIn("Partial work", reply["text"])
        self.assertIn("Completed with Codex", reply["text"])
        self.assertNotIn("continuation", reply)

    def test_manual_handoff_from_failed_result_and_stale_retry(self):
        self.write_providers(
            "print(json.dumps({'type':'result','is_error':True,'result':\"You've hit your 5-hour limit\"}))\n"
        )
        session = self.launch({"prompt": "Finish the task", "model": self.claude, "autoroute": True, "jev": True})
        self.assertEqual(session["model"], self.claude)
        last = session["messages"][-1]
        self.assertEqual(last["continuation"]["provider"], "codex")
        updated = self.launch({"continueReply": last["id"]})
        self.assertEqual(len(updated["messages"]), 2)
        self.assertEqual(updated["messages"][-1]["id"], last["id"])
        self.assertIn("Completed with Codex", updated["messages"][-1]["text"])
        self.assertEqual(server.start_chat({"sessionId": self.sid, "continueReply": last["id"]})[1], "continuation")

    def test_plan_handoff_keeps_read_only_permission(self):
        self.write_providers(
            "print(json.dumps({'type':'result','is_error':True,'result':\"You've hit your 5-hour limit\"}))\n"
        )
        session = self.launch({"prompt": "Plan the changes", "model": self.claude, "planMode": True, "permission": "full"})
        last = session["messages"][-1]
        self.assertTrue(last["planMode"])
        self.assertEqual(server.jobs[self.sid].setup[2], "readOnly")
        updated = self.launch({"continueReply": last["id"], "permission": "full"})
        self.assertTrue(updated["messages"][-1]["planMode"])
        self.assertEqual(server.jobs[self.sid].setup[2], "readOnly")
        self.assertEqual(updated["messages"][-1]["id"], last["id"])

    def test_initial_selection_uses_active_windows_and_keeps_unreported_accounts(self):
        codex = {"id": "default", "provider": "codex"}
        windows = {"claude": {"5h": {"percent": 90, "resetsAt": 200}},
                   "codex": {"week": {"percent": 40, "resetsAt": 200}}}
        with patch.object(server, "usage", windows):
            self.assertEqual(server.preferred_subscription(self.claude, 100)["provider"], "codex")
            self.assertIsNone(server.preferred_subscription(codex, 100))
            self.assertEqual(server.preferred_subscription(codex, 201)["provider"], "claude")
            windows["codex"] = {}
            self.assertIsNone(server.preferred_subscription(self.claude, 100))

    def test_normalizes_legacy_mac_question(self):
        session = {"id": self.sid, "messages": [
            {"role": "agent", "done": True, "text": "One choice left.\n<ask>{\"question\":\"Which layout?\",\"options\":[\"Compact\",\"Large\"]}</ask>"}
        ]}
        server.save_session(session)
        last = server.load_session(self.sid)["messages"][-1]
        self.assertEqual(last["text"], "One choice left.")
        self.assertEqual(last["ask"]["question"], "Which layout?")
        self.assertEqual(last["ask"]["options"], ["Compact", "Large"])


if __name__ == "__main__":
    unittest.main()
