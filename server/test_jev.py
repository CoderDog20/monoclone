"""Legacy routing flags must never override a normal chat's model."""
import unittest
from unittest.mock import patch

import jev
import server


class LegacyRoutingTests(unittest.TestCase):
    def test_retired_picker_is_inert(self):
        with patch("urllib.request.urlopen") as network:
            self.assertEqual(jev.route(None, {"jev": True}, {}), (None, None))
            network.assert_not_called()

    def test_normal_chats_use_selected_model(self):
        project = {"id": "p", "name": "Demo", "leadChat": "other"}
        for provider in ("claude", "codex", "ollama", "openrouter"):
            for flags in ({"jev": True}, {"autoroute": True}, {"jev": True, "autoroute": True, "unknown": 1}):
                with self.subTest(provider=provider, flags=flags):
                    model = {"id": "selected", "provider": provider, "name": "Selected"}
                    session = {"id": "ordinary", "messages": [], "projectId": "p"}
                    runner = {"ollama": "run_ollama", "openrouter": "run_openrouter"}.get(provider, "subscription_turn")
                    with patch.multiple(server, jobs={}, load_session=lambda _: session, save_session=lambda _: None,
                                        load_prefs=lambda: {"prompts": {}, "projects": [project]}, retitle_bg=lambda _: None), \
                            patch.object(server.desktop, "take_snapshot"), patch.object(server, runner, return_value=0) as run, \
                            patch.object(server, "preferred_subscription") as prefer, patch.object(jev, "route") as pick:
                        job, error = server.start_chat({"sessionId": "ordinary", "prompt": "hi", "model": model, **flags})
                        self.assertIsNone(error)
                        with job.cond:
                            self.assertTrue(job.cond.wait_for(lambda: job.done, timeout=2))
                        run.assert_called_once()
                        prefer.assert_not_called()
                        pick.assert_not_called()
                        self.assertEqual(job.setup[:2], (provider, "selected"))
                        self.assertNotIn("route", session["messages"][-1])
