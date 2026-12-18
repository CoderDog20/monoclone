"""The Codex desktop app rewrites ~/.codex/models_cache.json from an older engine.
The server must keep showing the catalog from the newest Codex client it has seen."""
import json, os, tempfile, unittest

SOURCE = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "server.py")).read()
HELPERS = SOURCE[SOURCE.index("def codex_version"):SOURCE.index("def codex_model_levels")]


class CodexCacheTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        home, base = os.path.join(self.dir.name, "home"), os.path.join(self.dir.name, "base")
        os.makedirs(os.path.join(home, ".codex")); os.makedirs(base)
        self.shared = os.path.join(home, ".codex", "models_cache.json")

        def read_json(path, default):
            try:
                with open(path) as f: return json.load(f)
            except Exception: return default

        def write_json(path, obj):
            with open(path, "w") as f: json.dump(obj, f)

        self.ns = {"os": os, "HOME": home, "BASE": base, "read_json": read_json, "write_json": write_json}
        exec(HELPERS, self.ns)

    def tearDown(self):
        self.dir.cleanup()

    def put(self, version, slugs):
        with open(self.shared, "w") as f:
            json.dump({"client_version": version, "models": [{"slug": s} for s in slugs]}, f)

    def first(self):
        return self.ns["codex_cache"]()["models"][0]["slug"]

    def test_older_desktop_catalog_does_not_hide_newer_models(self):
        self.put("0.177.4", ["gpt-6.3-astra", "gpt-6.2-astra"])
        self.assertEqual(self.first(), "gpt-6.3-astra")
        self.put("0.171.0-alpha.13.2", ["gpt-6.2-astra"])
        self.assertEqual(self.first(), "gpt-6.3-astra")

    def test_newer_client_replaces_kept_catalog(self):
        self.put("0.177.4", ["gpt-6.3-astra"]); self.first()
        self.put("0.178.0", ["gpt-7"])
        self.assertEqual(self.first(), "gpt-7")

    def test_missing_shared_file_uses_kept_catalog(self):
        self.put("0.177.4", ["gpt-6.3-astra"]); self.first()
        os.remove(self.shared)
        self.assertEqual(self.first(), "gpt-6.3-astra")


if __name__ == "__main__":
    unittest.main()
