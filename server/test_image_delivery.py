"""Real image bytes from tool output and persisted Codex rollouts."""
import base64
from datetime import datetime, timezone
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import images

PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a+BsAAAAASUVORK5CYII=")
URL = "data:image/png;base64," + base64.b64encode(PNG).decode()

class ImageDeliveryTests(unittest.TestCase):
    def test_stream_blocks_are_saved_once_and_retrievable(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(images, 'DIR', folder):
            seen = set()
            payload = {'result': {'content': [{'type': 'image', 'mimeType': 'image/png', 'data': URL.split(',')[1]}]}}
            names = images.collect_tool_pictures(payload, seen)
            self.assertEqual(len(names), 1)
            self.assertEqual(Path(images.file_path(names[0])).read_bytes(), PNG)
            self.assertEqual(images.collect_tool_pictures(payload, seen), [])
            self.assertEqual(images.tool_data_urls({'type':'text','text':URL}), [])
            self.assertEqual(images.tool_data_urls({'type':'image', 'source':{'type':'base64','media_type':'image/png','data':URL.split(',')[1]}}), [URL])

    def test_exec_omitted_tool_images_recovered_from_this_turn_only(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(images, 'CODEX_HOME', folder), patch.object(images, 'DIR', folder + '/images'):
            file = Path(folder, 'sessions', '2026', 'rollout-thread.jsonl'); file.parent.mkdir(parents=True)
            old = {'timestamp':'2020-01-01T00:00:00Z','type':'response_item','payload':{'type':'custom_tool_call_output','output':[{'type':'input_image','image_url':URL}]}}
            new = dict(old, timestamp='2026-12-09T12:00:00.000Z')
            file.write_text(json.dumps(old) + '\n' + json.dumps(new) + '\n')
            seen = set(); since = datetime(2026,1,1,tzinfo=timezone.utc).timestamp()
            names = images.codex_tool_pictures('thread', since, seen)
            self.assertEqual(len(names), 1)
            self.assertEqual(Path(images.file_path(names[0])).read_bytes(), PNG)
            self.assertEqual(images.codex_tool_pictures('thread', since, seen), [])
            self.assertEqual(images.codex_tool_pictures('../thread', since), [])

    def test_generated_stream_rollout_and_path_share_one_picture(self):
        import extras
        with tempfile.TemporaryDirectory() as folder, patch.object(images, 'DIR', folder + '/images'), patch.object(images, 'CODEX_HOME', folder):
            generated = Path(folder, 'generated_images', 'thread'); generated.mkdir(parents=True)
            shot = generated / 'shot.png'; shot.write_bytes(PNG)
            seen = set()
            payload = {'type': 'input_image', 'image_url': URL}
            names = images.collect_tool_pictures(payload, seen)
            self.assertEqual(images.codex_pictures('thread', 0, seen), [])
            text = images.markdown(names) + ' ![again](%s)' % shot
            shown = extras.attach_pictures(text, folder)
            self.assertEqual(len(images.LINK.findall(shown)), 1)
            self.assertEqual(images.save(PNG, 'PNG'), names[0])
