"""Questions from the model: the block leaves the words and is kept with the reply (same rules as AskUser.swift)."""
import os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import extras

class AskTests(unittest.TestCase):
    def test_block_becomes_a_question(self):
        text, q = extras.extract_ask('Pick one.\n<ask>{"question":"Which?","options":["A","B"]}</ask>')
        self.assertEqual(text, "Pick one."); self.assertEqual(q, {"question": "Which?", "options": ["A", "B"]})
    def test_last_block_wins_and_fences_are_read(self):
        _, q = extras.extract_ask('<ask>{"question":"Old?"}</ask> x <ask>```json\n{"question":"New?","choices":[{"label":"Yes"}]}\n```</ask>')
        self.assertEqual(q, {"question": "New?", "options": ["Yes"]})
    def test_plain_text_is_a_free_answer_question(self):
        self.assertEqual(extras.extract_ask("<ask>Name it?</ask>")[1], {"question": "Name it?", "options": []})
    def test_half_written_block_is_hidden(self):
        self.assertEqual(extras.strip_ask('Hi <ask>{"quest'), "Hi"); self.assertEqual(extras.strip_ask("Hi <as"), "Hi")
    def test_no_block_leaves_text_alone(self):
        self.assertEqual(extras.extract_ask("a < b"), ("a < b", None))
    def test_every_provider_is_told(self):
        self.assertIn("<ask>", extras.ASK_NOTE)

if __name__ == "__main__": unittest.main()
