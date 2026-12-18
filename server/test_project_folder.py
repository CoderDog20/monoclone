import os
import tempfile
import unittest
from unittest.mock import patch
import server


class ProjectFolderTests(unittest.TestCase):
    def test_home_native_mirror_and_nested_folder(self):
        with tempfile.TemporaryDirectory() as home, patch.multiple(server, HOME=home, MIRROR=os.path.join(home, "mirrors")):
            self.assertEqual(server.resolve_folder("/Users/fixture"), home)
            self.assertEqual(server.resolve_folder("/Users/fixture/"), home)
            path = "/Users/fixture/GitHub/Project"
            native = os.path.join(home, "GitHub", "Project")
            os.makedirs(native)
            self.assertEqual(server.resolve_folder(path), os.path.realpath(native))
            mirrored = server.mirror_dir(path)
            os.makedirs(os.path.join(mirrored, "Sources"))
            self.assertEqual(server.resolve_folder(path), mirrored)
            self.assertEqual(server.resolve_folder(path + "/Sources"), os.path.join(mirrored, "Sources"))
            self.assertEqual(server.resolve_folder(path + "/Missing"), path + "/Missing")
            os.symlink(home, os.path.join(mirrored, "outside"))
            self.assertEqual(server.resolve_folder(path + "/outside"), path + "/outside")

    def test_missing_project_does_not_start_a_turn_in_home(self):
        with tempfile.TemporaryDirectory() as home, patch.multiple(server, HOME=home, DATA=home, MIRROR=os.path.join(home, "mirrors"), jobs={}):
            job, err = server.start_chat(dict(sessionId="empty-project", folder="/Users/fixture/GitHub/Unavailable", prompt="test"))
            self.assertIsNone(job)
            self.assertEqual(err, "folder")
            self.assertIsNone(server.load_session("empty-project"))
