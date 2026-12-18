"""Usage History: per-reply dedupe, incognito skipped, dates, bounded host logs, nothing sensitive returned."""
import json
import os
import tempfile
import unittest
from datetime import date, datetime

import usage_history as uh

TODAY = date(2026, 12, 10)


def ms(y, m, d, h=12): return int(datetime(y, m, d, h).timestamp() * 1000)


def reply(i, stats, created): return {"id": i, "role": "agent", "text": "SECRET reply text", "stats": stats, "created": created, "done": True}


class UsageHistoryTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.data = os.path.join(self.tmp.name, "sessions"); os.makedirs(self.data)
        self.home = os.path.join(self.tmp.name, "home"); os.makedirs(self.home)

    def session(self, sid, messages, **extra):
        s = {"id": sid, "model": {"id": "llama3", "provider": "ollama"}, "messages": messages, "title": "SECRET title", "folder": "/secret/folder"}
        s.update(extra)
        with open(os.path.join(self.data, sid + ".json"), "w") as f: json.dump(s, f)

    def build(self, **q): return uh.build(self.data, q or {"days": "30"}, home=self.home, today=TODAY, host_logs=False)

    def test_local_and_cloud_replies_use_per_message_model_and_date(self):
        self.session("a", [reply("1", "qwen3 on your server · 100 in · 20 out · 30.0 tok/s", ms(2026, 12, 9)),
                           reply("2", "openai/gpt · 50 in · 5 out · $0.0100", ms(2026, 12, 1))])
        d = self.build()
        self.assertEqual(d["totals"], {"input": 150, "output": 25, "cached": 0, "total": 175, "replies": 2})
        self.assertEqual({r["model"] for r in d["models"]}, {"qwen3", "openai/gpt"})
        self.assertEqual({r["provider"] for r in d["providers"]}, {"ollama", "openrouter"})
        by_day = {x["date"]: x["total"] for x in d["daily"]}
        self.assertEqual((by_day["2026-12-09"], by_day["2026-12-01"]), (120, 55))

    def test_same_reply_in_two_places_counts_once_and_larger_wins(self):
        self.session("a", [reply("same", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 12, 9))])
        self.session("b", [reply("same", "m · 40 in · 5 out · 1.0 tok/s", ms(2026, 12, 9))])
        t = self.build()["totals"]
        self.assertEqual((t["replies"], t["input"]), (1, 40))

    def test_incognito_deleted_and_user_messages_are_skipped(self):
        self.session("a", [reply("1", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 12, 9))], incognito=True)
        self.session("b", [reply("2", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 12, 9))], deleted=True)
        self.session("c", [dict(reply("3", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 12, 9)), role="user")])
        self.assertEqual(self.build()["totals"]["replies"], 0)

    def test_range_filters_and_validates(self):
        self.session("a", [reply("1", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 10, 1))])
        self.assertEqual(self.build(days="30")["totals"]["replies"], 0)
        self.assertEqual(self.build(**{"from": "2026-10-01", "to": "2026-10-01"})["totals"]["replies"], 1)
        for bad in ({"from": "nope"}, {"from": "2026-12-09", "to": "2026-01-01"}, {"from": "2020-01-01", "to": "2026-12-10"}):
            with self.assertRaises(uh.RangeError): self.build(**bad)

    def test_response_has_no_transcripts_or_paths(self):
        self.session("a", [reply("1", "m · 10 in · 5 out · 1.0 tok/s", ms(2026, 12, 9))])
        raw = json.dumps(self.build())
        for secret in ("SECRET", "/secret/folder"): self.assertNotIn(secret, raw)

    def test_host_logs_dedupe_and_label_coverage(self):
        proj = os.path.join(self.home, ".claude", "projects", "p"); os.makedirs(proj)
        line = lambda out: json.dumps({"type": "assistant", "timestamp": "2026-12-09T12:00:00Z", "message": {"id": "m1", "model": "claude-x", "content": "SECRET", "usage": {"input_tokens": 3, "cache_read_input_tokens": 7, "output_tokens": out}}})
        with open(os.path.join(proj, "a.jsonl"), "w") as f: f.write(line(2) + "\n" + line(9) + "\nnot json\n")
        cdx = os.path.join(self.home, ".codex", "sessions"); os.makedirs(cdx)
        ev = lambda i, o, t: json.dumps({"type": "event_msg", "timestamp": "2026-12-09T13:00:00Z", "payload": {"type": "token_count", "info": {"total_token_usage": {"input_tokens": i, "output_tokens": o, "total_tokens": i + o, "cached_input_tokens": 1}}}})
        with open(os.path.join(cdx, "s.jsonl"), "w") as f:
            f.write(json.dumps({"type": "session_meta", "payload": {"id": "s1", "creator_account_id": "ACCT"}}) + "\n")
            f.write(json.dumps({"type": "turn_context", "payload": {"model": "gpt-x"}}) + "\n" + ev(10, 5, 15) + "\n" + ev(30, 10, 40) + "\n")
        d = uh.build(self.data, {"days": "30"}, home=self.home, today=TODAY)
        by = {r["model"]: r for r in d["models"]}
        self.assertEqual((by["claude-x"]["input"], by["claude-x"]["output"], by["claude-x"]["cached"]), (10, 9, 7))  # one message, larger copy
        self.assertEqual((by["gpt-x"]["input"], by["gpt-x"]["output"]), (30, 10))  # deltas sum to the final total
        host = {(r["date"], r["provider"], r["model"]): (r["input"], r["output"]) for r in d["hostDaily"]}
        self.assertEqual(host, {("2026-12-09", "claude", "claude-x"): (10, 9), ("2026-12-09", "codex", "gpt-x"): (30, 10)})
        raw = json.dumps(d)
        self.assertNotIn("ACCT", raw); self.assertNotIn("SECRET", raw)
        self.assertTrue(any("Mac" in c["source"] and c["status"] == "not synced" for c in d["coverage"]))

    def test_oversized_log_is_skipped_not_read(self):
        proj = os.path.join(self.home, ".claude", "projects", "p"); os.makedirs(proj)
        with open(os.path.join(proj, "a.jsonl"), "w") as f: f.write("x" * 100)
        old = uh.MAX_LOG_FILE_BYTES; uh.MAX_LOG_FILE_BYTES = 10; self.addCleanup(setattr, uh, "MAX_LOG_FILE_BYTES", old)
        d = uh.build(self.data, {"days": "30"}, home=self.home, today=TODAY)
        self.assertIn("may be low", json.dumps(d["coverage"]))

    def row(self, **over):
        r = {"date": "2026-12-09", "provider": "claude", "model": "claude-x", "input": 10, "cached": 4, "output": 5, "requests": 2}
        r.update(over); return r

    def test_mac_snapshot_validation_rejects_extra_or_bad_fields(self):
        bad = [{"rows": [self.row(account="me")]}, {"rows": [self.row(path="/x")]}, {"rows": [self.row(provider="ollama")]},
               {"rows": [self.row(date="2025-01-01")]}, {"rows": [self.row(cached=11)]}, {"rows": [self.row(input=-1)]},
               {"rows": [self.row(requests=True)]}, {"rows": [self.row()], "host": "mac"}, {"rows": "x"}, []]
        for body in bad:
            with self.assertRaises(uh.SnapshotError, msg=body): uh.clean_snapshot(body, TODAY)

    def test_mac_snapshot_dedupes_stores_one_and_merges_with_labels(self):
        path = os.path.join(self.tmp.name, "mac.json")
        rows = [self.row(), self.row(input=40, output=5), self.row(provider="codex", model="gpt-x")]
        out = uh.save_snapshot(path, {"rows": rows}, today=TODAY, now=datetime(2026, 12, 10, 10).astimezone())
        self.assertEqual(out["rows"], 2)
        uh.save_snapshot(path, {"rows": [self.row(input=1, cached=0, output=1)]}, today=TODAY, now=datetime(2026, 12, 10, 11).astimezone())
        self.assertEqual(len(uh.load_snapshot(path)["rows"]), 1)  # replaced, not appended
        uh.save_snapshot(path, {"rows": rows}, today=TODAY, now=datetime(2026, 12, 10, 10).astimezone())
        self.session("a", [reply("1", "m · 7 in · 3 out · 1.0 tok/s", ms(2026, 12, 9))])
        d = uh.build(self.data, {"days": "30"}, home=self.home, today=TODAY, host_logs=False, mac_path=path, now=datetime(2026, 12, 10, 12).astimezone())
        self.assertEqual(d["totals"]["input"], 7 + 40 + 10)
        self.assertEqual(d["totals"]["replies"], 1 + 2 + 2)
        self.assertEqual({(r["provider"], r["source"]) for r in d["providers"]}, {("ollama", "server"), ("claude", "mac"), ("codex", "mac")})
        self.assertEqual(d["macSnapshot"]["ageSeconds"], 7200)
        self.assertTrue(any(c["status"] == "snapshot" and "2 hours" in c["detail"] for c in d["coverage"]))
        self.assertNotIn("SECRET", json.dumps(d))


if __name__ == "__main__":
    unittest.main()
