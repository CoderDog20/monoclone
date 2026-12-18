"""Transcript sync regressions without network access or real user data."""
import copy
import glob
import io
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import away

class SyncOfflineTests(unittest.TestCase):
    def test_all_transcripts_sync_without_changing_execution_settings(self):
        with tempfile.TemporaryDirectory() as folder:
            stored = {}
            server = SimpleNamespace(BASE=folder, jobs={}, now_ms=lambda: 200,
                load_session=lambda sid: copy.deepcopy(stored.get(sid)),
                save_session=lambda value: stored.update({value['id']: copy.deepcopy(value)}),
                write_json=lambda path, value: Path(path).write_text(json.dumps(value)))
            for provider in ('claude', 'codex', 'ollama', 'openrouter'):
                sid = '12345678-' + provider
                stored[sid] = dict(id=sid, updated=100, folder='/home/user/project', permission='readOnly', agentSessionID='original')
                incoming = dict(id=sid, updated=150, folder='/etc', permission='full', agentSessionID='foreign',
                    model=dict(id='test', provider=provider), messages=[dict(id='m', role='agent', text='wallpaper', route='route', background=1)])
                self.assertEqual(away.push_chat(server, sid, incoming), {'kept':'client'})
                saved = stored[sid]
                self.assertEqual(saved['model']['provider'], provider)
                self.assertEqual((saved['folder'], saved['permission'], saved['agentSessionID']), ('/home/user/project', 'readOnly', 'original'))
                self.assertEqual(saved['messages'][0]['route'], 'route')
                server.jobs[sid] = SimpleNamespace(done=False)
                self.assertEqual(away.push_chat(server, sid, incoming), {'kept':'refused'})

    def test_away_listing_uses_arrival_time_for_old_and_paid_chats(self):
        with tempfile.TemporaryDirectory() as folder:
            paid = dict(id='12345678-paid', model=dict(provider='codex'), messages=[dict(text='wallpaper')], updated=1, saved=200)
            Path(folder, 'paid.json').write_text(json.dumps(paid))
            server = SimpleNamespace(H=object, BASE=folder, DATA=folder, glob=glob, now_ms=lambda: 250,
                read_json=lambda path, default: json.loads(Path(path).read_text()), meta=lambda value: value)
            with patch.object(away, 'token', return_value='fixture'):
                handler = away.handler(server)
            request = SimpleNamespace(path='/api/sessions?since=100', headers={}, rfile=io.BytesIO(),
                authed=lambda: True, send=lambda status, body: (status, body))
            status, body = handler.route(request, 'GET')
            self.assertEqual(status, 200)
            self.assertEqual(body['sessions'], [paid])

class SessionListingTests(unittest.TestCase):
    def test_incremental_listing_and_atomic_replacement(self):
        import session_sync
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "chat.json")
            def replace(text):
                tmp = Path(folder, "temp")
                tmp.write_text(json.dumps(dict(updated=1, saved=7, messages=[dict(text=text)])))
                tmp.replace(path)
            reads = []
            def read(p, default):
                reads.append(p)
                return json.loads(Path(p).read_text())
            def summary(c):
                return c["messages"][0]["text"]
            replace("old")
            for _ in range(100):
                self.assertEqual(session_sync.listing(folder, 0, read, summary), ["old"])
            self.assertEqual(len(reads), 1)
            replace("new")
            self.assertEqual(session_sync.listing(folder, 6, read, summary), ["new"])
            self.assertEqual(session_sync.listing(folder, 7, read, summary), [])
            self.assertEqual(len(reads), 2)
            self.assertEqual(session_sync.listing(folder, 0, read, summary, lambda _: False), [])

    def test_stale_snapshots_and_partial_streams(self):
        import session_sync
        def doc(text, done):
            return dict(messages=[dict(role="user", text="question"),dict(role="agent", text=text, done=done)])
        unsafe = session_sync.would_lose_messages
        self.assertTrue(unsafe(doc("abc", True), doc("ab", False)))
        self.assertTrue(unsafe(doc("abc", True), doc("xyz", True)))
        self.assertFalse(unsafe(doc("ab", False), doc("abc", True)))
        self.assertFalse(unsafe(doc("abc", True), doc("abc", True)))
