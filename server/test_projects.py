"""Projects and attached pictures: the server helpers, run without sockets or user state."""
import ast
import base64
import json
import os
import tempfile
import unittest
from pathlib import Path

import images

PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")


def load(names, **extra):
    tree = ast.parse(Path(__file__).with_name("server.py").read_text())
    nodes = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in names]
    ns = dict(images=images, json=json, os=os, **extra)
    exec(compile(ast.Module(body=nodes, type_ignores=[]), "server.py", "exec"), ns)
    return ns


class ProjectTests(unittest.TestCase):
    def test_merge_newest_copy_wins_and_deletions_stay(self):
        ns = load(["merge_projects"])
        old = [{"id": "a", "name": "Old", "created": 1, "updated": 1}, {"id": "b", "name": "Keep", "created": 2, "updated": 5}]
        new = [{"id": "a", "name": "New", "created": 1, "updated": 9}, {"id": "b", "name": "Keep", "created": 2, "updated": 3, "deleted": True}, {"id": "c", "name": "C", "created": 3, "updated": 1}, {"bad": 1}]
        out = {p["id"]: p for p in ns["merge_projects"](old, new)}
        self.assertEqual(out["a"]["name"], "New")
        self.assertFalse(out["b"].get("deleted"))
        self.assertIn("c", out)
        self.assertEqual(len(out), 3)

    def test_note_has_instructions_and_skips_deleted_and_incognito(self):
        projects = [{"id": "p", "name": "MonoClone", "instructions": "Use Swift."}, {"id": "q", "name": "Gone", "instructions": "x", "deleted": True}]
        ns = load(["project_note"], orchestrator=__import__("orchestrator"), load_prefs=lambda: {"projects": projects})
        note = ns["project_note"]
        self.assertIn("MonoClone", note({"projectId": "p"}))
        self.assertIn("Use Swift.", note({"projectId": "p"}))
        self.assertEqual(note({"projectId": "q"}), "")
        self.assertEqual(note({"projectId": "p", "incognito": True}), "")
        self.assertEqual(note({}), "")


class PictureTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        images.DIR = self.dir.name
        self.name = images.save(PNG, "png")
        self.sess = {"messages": [{"role": "user", "text": "what is this? ![picture](mc-image:%s)" % self.name}, {"role": "agent", "text": ""}]}
        self.ns = load(["user_pictures", "attach_pictures", "claude_image_blocks"])

    def tearDown(self): self.dir.cleanup()

    def test_ollama_gets_raw_base64(self):
        msgs = [{"role": "system", "content": "s"}, {"role": "user", "content": "what is this? [picture]"}]
        self.ns["attach_pictures"](msgs, dict(self.sess, model={"provider": "ollama"}))
        self.assertEqual(base64.b64decode(msgs[1]["images"][0]), PNG)
        self.assertIsInstance(msgs[1]["content"], str)

    def test_openrouter_gets_image_parts(self):
        msgs = [{"role": "user", "content": "what is this? [picture]"}]
        self.ns["attach_pictures"](msgs, dict(self.sess, model={"provider": "openrouter"}))
        parts = msgs[0]["content"]
        self.assertEqual(parts[0]["type"], "text")
        self.assertTrue(parts[1]["image_url"]["url"].startswith("data:image/png;base64,"))

    def test_claude_block_and_missing_file(self):
        block = self.ns["claude_image_blocks"]([self.name, "0" * 32 + ".png"])
        self.assertEqual(len(block), 1)
        self.assertEqual(block[0]["source"]["media_type"], "image/png")
        self.assertEqual(self.ns["user_pictures"]({"messages": [{"role": "user", "text": "![picture](mc-image:%s)" % ("1" * 32 + ".png")}]}), [])

    def test_at_most_four(self):
        names = [images.save(PNG + bytes([i]), "png") for i in range(6)]
        sess = {"messages": [{"role": "user", "text": " ".join("![picture](mc-image:%s)" % n for n in names)}]}
        self.assertEqual(len(self.ns["user_pictures"](sess)), 4)


if __name__ == "__main__":
    unittest.main()
