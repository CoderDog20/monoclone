"""Model pairs used when a subscription is full, and the order of subscriptions to try."""
import unittest
from unittest.mock import patch

import server

CODEX = [{"id": "gpt-6.3-astra", "name": "GPT-6.3-Astra", "provider": "codex"},
         {"id": "gpt-6.2-sol", "name": "GPT-6.2-Sol", "provider": "codex"},
         {"id": "gpt-6.1-terra", "name": "GPT-6.1-Terra", "provider": "codex"}]
PROFILES = [{"id": "dad", "label": "Dad's Claude", "configDir": "/tmp/claude-dad"}]


def claude(word):
    return next(m for m in server.CLAUDE_MODELS if word in m["id"])


class ModelPairTests(unittest.TestCase):
    def setUp(self):
        for target, value in (("codex_models", lambda: CODEX), ("claude_profiles", lambda: [])):
            patcher = patch.object(server, target, value); patcher.start(); self.addCleanup(patcher.stop)

    def test_claude_to_codex(self):
        for word, expected in (("opus-5", "gpt-6.3-astra"), ("sonnet-5", "gpt-6.2-sol"), ("haiku-5", "gpt-6.1-terra")):
            self.assertEqual(server.alternate_subscription(claude(word), ())["id"], expected)

    def test_codex_to_claude(self):
        for slug, expected in (("gpt-6.3-astra", "claude-opus-5-5"), ("gpt-6.2-sol", "claude-sonnet-5-5"), ("gpt-6.1-terra", "claude-haiku-5-5")):
            model = next(m for m in CODEX if m["id"] == slug)
            self.assertEqual(server.alternate_subscription(model, ())["id"], expected)

    def test_nothing_left_without_profiles(self):
        self.assertIsNone(server.alternate_subscription(claude("opus-5"), ("claude", "codex")))

    def test_extra_profile_comes_last_and_keeps_the_strength(self):
        with patch.object(server, "claude_profiles", lambda: PROFILES):
            codex = server.alternate_subscription(claude("sonnet-5"), ("claude",))
            self.assertEqual(codex["id"], "gpt-6.2-sol")
            third = server.alternate_subscription(codex, ("claude", "codex"))
            self.assertEqual((third["id"], third["account"]), ("claude-sonnet-5-5", "dad"))
            self.assertEqual(server.slot_label(third), "Dad's Claude")
            self.assertIsNone(server.alternate_subscription(third, ("claude", "codex", "claude:dad")))

    def test_profile_sets_config_dir(self):
        with patch.object(server, "claude_profiles", lambda: PROFILES):
            _, env = server.cli_command(dict(claude("opus-5"), account="dad"), "auto", None, None, "", False)
            self.assertEqual(env["CLAUDE_CONFIG_DIR"], "/tmp/claude-dad")


if __name__ == "__main__":
    unittest.main()
