"""Regression tests for chat fallback and notices, without user state or providers."""
import ast
import http.client
import io
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
import urllib.error


def functions(*names):
    tree = ast.parse(Path(__file__).with_name('server.py').read_text())
    return compile(ast.Module(body=[n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in names], type_ignores=[]), 'server.py', 'exec')


class ModelBehaviorTests(unittest.TestCase):
    def test_persistent_effort_uses_the_selected_models_catalog(self):
        import os
        models = [
            {"slug": "long", "visibility": "list", "supported_reasoning_levels": ["medium", {"effort": "persistent"}]},
            {"slug": "short", "visibility": "list", "supported_reasoning_levels": ["medium"]},
        ]
        ns = dict(os=os, HOME="/tmp", BASE="/tmp", read_json=lambda *args: {"models": models}, write_json=lambda *args: None, connectors=SimpleNamespace(configured=lambda: {}))
        exec(functions("codex_version", "codex_cache", "codex_models", "codex_model_levels", "codex_tagged", "effort_level", "connectors_on", "claude_profiles", "cli_command"), ns)
        supported, unsupported = ns["codex_tagged"]()
        self.assertEqual(supported["reasoningEfforts"], ["medium", "persistent"])
        self.assertEqual(unsupported["reasoningEfforts"], ["medium"])
        for model, expected in [(supported, "persistent"), (unsupported, "medium")]:
            args, _ = ns["cli_command"](model, "readOnly", "persistent", None, "", False)
            self.assertIn(f'model_reasoning_effort="{expected}"', args)

    def run_model(self, error):
        requests, chunks = [], []
        def stream(job, path, payload):
            requests.append(payload)
            if len(requests) == 1:
                raise urllib.error.HTTPError('http://ollama/api/chat', 400, 'Bad Request', {}, io.BytesIO(error))
            return io.BytesIO(b'{"message":{"content":"Hello"},"done":true}\n')
        def loop(job, acc, sess, body, system, folder, call, **kwargs):
            return call([{'role':'system', 'content':'Use tools'}], [{'function':{'name':'read_file'}}])
        ns = dict(json=json, http=http, urllib=urllib, localimage=SimpleNamespace(MODEL={'id':'picture'}),
                  missing_model=lambda m:None, ctx_limits=lambda m:(None,8192,None), ollama_size=lambda m:1,
                  REPEAT_DEFAULTS={}, BUDGET_DEFAULTS={'think_budget':1000,'answer_limit':700}, clean_options=lambda b:{}, ollama_ps=lambda m:True, KEEP_ALIVE='30m',
                  apply_ollama_thinking=lambda *a:None, ollama_stream=stream, agent_loop=loop,
                  is_looping=lambda text:False, ThinkSplitter=lambda:SimpleNamespace(feed=lambda text:(text,'')))
        ns['new_luck'] = lambda: self.luck
        exec(functions('run_ollama','chat_keep_alive','without_tool_instructions','clean_budget','tokens_of','pressure_of','forced_prompt'), ns)
        result=ns['run_ollama'](SimpleNamespace(stop=False, emit=lambda event:None), SimpleNamespace(text=chunks.append, capability=lambda notice: None),
                              {'model':{'id':'gemma3:4b'}}, {}, '', '/tmp')
        return result, requests, chunks

    def test_unsupported_tools_retry_same_model_without_inserting_notice_in_reply(self):
        result, requests, chunks=self.run_model(b'{"error":"gemma3 does not support tools"}')
        self.assertEqual(result, ('Hello', []))
        self.assertEqual(chunks, ['Hello'])
        self.assertEqual([r['model'] for r in requests], ['gemma3:4b','gemma3:4b'])
        self.assertNotIn('tools', requests[1])
        self.assertIn('explain the limitation for that action', requests[1]['messages'][0]['content'])

    def test_other_bad_requests_are_not_hidden_as_tool_fallback(self):
        with self.assertRaises(urllib.error.HTTPError):
            self.run_model(b'{"error":"invalid context length"}')


    luck = 0.5  # fixed so a test knows exactly when the pressure beats it

    def run_budget(self, model, options, streams):
        """Runs run_ollama with canned Ollama streams; returns (result, [(path, payload)], text, thinking)."""
        sent, said, thought = [], [], []
        def stream(job, path, payload):
            sent.append((path, payload)); return io.BytesIO(streams[len(sent) - 1])
        def loop(job, acc, sess, body, system, folder, call, **kwargs):
            return call([{'role':'system', 'content':'S'}, {'role':'user', 'content':'explain tides'}], [])
        ns = dict(json=json, http=http, urllib=urllib, localimage=SimpleNamespace(MODEL={'id':'picture'}), uuid=__import__('uuid'),
                  missing_model=lambda m:None, ctx_limits=lambda m:(None,8192,None), ollama_size=lambda m:1,
                  REPEAT_DEFAULTS={}, BUDGET_DEFAULTS={'think_budget':1000,'answer_limit':700}, clean_options=lambda b:{}, ollama_ps=lambda m:True, KEEP_ALIVE='30m',
                  apply_ollama_thinking=lambda *a:None, thinking_off=lambda payload, m: payload.update(think=False), ollama_stream=stream, agent_loop=loop,
                  record_tps=lambda *a:None, is_looping=lambda text:False, ThinkSplitter=lambda:SimpleNamespace(feed=lambda text:(text,'')))
        ns['new_luck'] = lambda: self.luck
        exec(functions('run_ollama','chat_keep_alive','without_tool_instructions','clean_budget','tokens_of','pressure_of','forced_prompt'), ns)
        acc = SimpleNamespace(text=said.append, think=thought.append, msg={})
        result = ns['run_ollama'](SimpleNamespace(stop=False, emit=lambda event:None), acc,
                                  {'model':{'id':model}}, {'options': options}, '', '/tmp')
        return result, sent, ''.join(said), ''.join(thought)

    def line(self, **message): return (json.dumps({'message': dict({'role':'assistant','content':''}, **message)}) + '\n').encode()

    def test_long_thinking_is_cut_and_a_model_that_can_stop_thinking_is_asked_again(self):
        stream1 = self.line(thinking='hmm ' * 100) + self.line(thinking='never read')
        stream2 = self.line(content='Tides come from the Moon.') + b'{"done":true}\n'
        result, sent, said, thought = self.run_budget('twil:8b', {'think_budget': 20}, [stream1, stream2])
        self.assertEqual([p for p, _ in sent], ['/api/chat', '/api/chat'])
        self.assertIs(sent[1][1]['think'], False)
        self.assertEqual(result[0], 'Tides come from the Moon.')
        self.assertIn('Thinking limit', thought); self.assertNotIn('never read', thought)

    def test_long_thinking_of_a_model_that_cannot_stop_is_closed_for_it(self):
        stream1 = self.line(thinking='hmm ' * 100)
        stream2 = b'{"response":"Tides come from the Moon."}\n{"done":true}\n'
        result, sent, said, thought = self.run_budget('qwen3:4b', {'think_budget': 20}, [stream1, stream2])
        self.assertEqual([p for p, _ in sent], ['/api/chat', '/api/generate'])
        raw = sent[1][1]
        self.assertTrue(raw['raw'])
        self.assertIn('hmm hmm', raw['prompt']); self.assertIn('</think>', raw['prompt']); self.assertIn('<|im_start|>user\nexplain tides', raw['prompt'])
        self.assertEqual(said, 'Tides come from the Moon.')

    def test_a_long_answer_is_cut_with_a_note(self):
        long = self.line(content='Sentence number one says something. ' * 40)
        result, sent, said, thought = self.run_budget('twil:8b', {'answer_limit': 25}, [long])
        self.assertEqual(len(sent), 1)
        self.assertIn('Cut off: the reply ran well past the length limit of about 25 tokens', said)

    def test_pressure_grows_past_the_limit_and_has_no_fixed_cutoff(self):
        ns = {}; exec(functions('pressure_of'), ns); p = ns['pressure_of']
        self.assertEqual(p(1000, 1000), 0); self.assertEqual(p(10, 1000), 0); self.assertEqual(p(5000, 0), 0)
        self.assertAlmostEqual(p(2000, 1000), 2 / 3)
        self.assertLess(p(1100, 1000), p(1500, 1000)); self.assertLess(p(1500, 1000), p(3000, 1000))

    def test_a_little_past_the_limit_is_forgiven_when_luck_is_high(self):
        self.luck = 3.0
        long = self.line(content='Sentence number one says something. ' * 5)  # about 45 tokens against a limit of 25
        result, sent, said, thought = self.run_budget('twil:8b', {'answer_limit': 25}, [long + b'{"done":true}\n'])
        self.assertNotIn('Cut off', said)
        self.luck = 0.5

    def test_eof_without_done_is_not_success(self):
        with self.assertRaises(EOFError):
            self.run_budget("twil:8b", {}, [self.line(content="partial")])
        with self.assertRaises(EOFError):
            self.run_budget("qwen3:4b", {"think_budget": 20}, [self.line(thinking="hmm " * 100), b'{"response":"partial"}'])

    def test_zero_turns_the_limits_off(self):
        long = self.line(thinking='hmm ' * 500) + self.line(content='Sentence. ' * 500)
        result, sent, said, thought = self.run_budget('twil:8b', {'think_budget': 0, 'answer_limit': 0}, [long + b'{"done":true}\n'])
        self.assertNotIn('Cut off', said); self.assertNotIn('Thinking limit', thought)

    def test_write_approval_is_accepted_only_once(self):
        import threading
        from unittest.mock import patch
        import desktop

        event = threading.Event()
        answer = {"ok": False}
        with patch.object(desktop, "approvals", {"review": (event, answer, None)}):
            self.assertTrue(desktop.approve("review", True))
            self.assertTrue(event.is_set())
            self.assertFalse(desktop.approve("review", False))
            self.assertTrue(answer["ok"])

    def test_local_keep_loaded_time_is_bounded_and_ignored_away(self):
        ns = {'KEEP_ALIVE': '30m'}
        exec(functions('chat_keep_alive'), ns)
        read = ns['chat_keep_alive']
        self.assertEqual(read({'options': {'keep_loaded_minutes': 0}}), '0m')
        self.assertEqual(read({'options': {'keep_loaded_minutes': 999}}), '60m')
        self.assertEqual(read({'options': {'keep_loaded_minutes': True}}), '30m')
        self.assertEqual(read({'noTools': True, 'options': {'keep_loaded_minutes': 0}}), '30m')

    def test_limits_are_read_and_clamped(self):
        ns = {'BUDGET_DEFAULTS': {'think_budget': 1000, 'answer_limit': 700}}
        exec(functions('clean_budget','tokens_of'), ns)
        self.assertEqual(ns['clean_budget'](None), {'think_budget': 1000, 'answer_limit': 700})
        self.assertEqual(ns['clean_budget']({'think_budget': -5, 'answer_limit': 10**9}), {'think_budget': 0, 'answer_limit': 32768})
        self.assertEqual(ns['clean_budget']({'think_budget': True, 'answer_limit': 'x'}), {'think_budget': 1000, 'answer_limit': 700})
        self.assertEqual(ns['tokens_of']('abcd' * 10), 10)

    def test_cli_does_not_predict_sandbox_failure(self):
        tree=ast.parse(Path(__file__).with_name('server.py').read_text())
        run=next(n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name=='run_cli')
        self.assertNotIn('codex_sandbox_works',ast.unparse(run))
        self.assertNotIn('SANDBOX_NOTE',ast.unparse(run))


if __name__ == '__main__':
    unittest.main()
