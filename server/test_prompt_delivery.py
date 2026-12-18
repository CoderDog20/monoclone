"""Prompt channels, subscription command isolation and compaction rollout boundaries."""
import ast
from datetime import datetime
import glob
import json
import os
import re
from pathlib import Path
import tempfile
import time
import unittest
import uuid
from prompt_policy import migrate, QUIET_START

class DeliveryTests(unittest.TestCase):
    def code(self, names, home):
        tree = ast.parse(Path(__file__).with_name('server.py').read_text())
        nodes = [n for n in tree.body if isinstance(n, (ast.FunctionDef, ast.ClassDef)) and n.name in names]
        ns = dict(os=os, glob=glob, json=json, HOME=home, re=re, time=time, datetime=datetime, uuid=uuid, connectors=__import__('types').SimpleNamespace(configured=lambda: {}), BASE='/tmp', read_json=lambda *a: [])
        exec(compile(ast.Module(body=nodes, type_ignores=[]), 'server.py', 'exec'), ns)
        return ns

    def test_separate_instruction_channel_on_new_and_resumed_codex(self):
        ns = self.code(['cli_command', 'effort_level', 'connectors_on', 'claude_profiles'], '/tmp')
        instruction = 'Quiet.\nQuote "hello"'
        for resume in [None, 'thread']:
            args, env = ns['cli_command']({'provider':'codex', 'id':'default'}, 'readOnly', 'low', resume, instruction, False)
            setting = [a for a in args if a.startswith('developer_instructions=')]
            self.assertEqual(len(setting), 1)
            self.assertEqual(json.loads(setting[0].split('=', 1)[1]), instruction)
            self.assertNotIn('OPENAI_API_KEY', env)

    def test_provider_commands_and_skill_arguments(self):
        with tempfile.TemporaryDirectory() as home:
            for root, name in [('.claude/skills', 'claude-only'), ('.agents/skills', 'codex-only'), ('.codex/skills/.system', 'system-only')]:
                path = Path(home, root, name, 'SKILL.md'); path.parent.mkdir(parents=True)
                path.write_text('---\ndescription: Test skill\n---\nUse this skill.')
            ns = self.code(['front', 'slash_commands', 'codex_skill_files', 'codex_skill_prompt'], home)
            commands = ns['slash_commands'](home)
            self.assertEqual(next(x['provider'] for x in commands if x['name'] == 'claude-only'), 'claude')
            self.assertEqual(next(x['provider'] for x in commands if x['name'] == 'codex-only'), 'codex')
            self.assertIn('system-only', ns['codex_skill_files'](home))
            prompt = ns['codex_skill_prompt']('/codex-only build a thing', home)
            self.assertIn('SKILL.md', prompt)
            self.assertTrue(prompt.endswith('build a thing'))
            self.assertEqual(ns['codex_skill_prompt']('/unknown unchanged', home), '/unknown unchanged')

    def test_compaction_reader_ignores_old_and_partial_records(self):
        with tempfile.TemporaryDirectory() as home:
            ns = self.code(['CodexCompactions'], home)
            directory = Path(home, '.codex/sessions'); directory.mkdir(parents=True)
            path = directory / 'rollout-thread.jsonl'
            event = dict(type='compacted', timestamp='2026-12-09T12:00:00.000Z')
            line = json.dumps(event) + '\n'
            path.write_text(line + line[:-1])
            monitor = ns['CodexCompactions'](0, lambda _: None)
            self.assertEqual(len(monitor.poll('thread', force=True)), 1)
            self.assertEqual(monitor.poll('thread', force=True), [])
            with path.open('a') as file: file.write('\n')
            self.assertEqual(len(monitor.poll('thread', force=True)), 1)
            monitor.close()

    def test_quiet_rule_is_added_once(self):
        result = migrate({'subscription':'My rule', 'local':'Local rule'})
        self.assertEqual(migrate(result), result)
        for value in result.values(): self.assertEqual(value.count(QUIET_START), 1)
