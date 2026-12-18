import unittest
from prompt_policy import migrate, merge_update, TAG_POLICY, FINAL_CHANGELOG


class PromptPolicyTests(unittest.TestCase):
    def test_merge_preserves_custom_rules_and_replaces_old_tag_rule(self):
        got = migrate({'subscription': 'Keep my custom rule.\nPrefix claims with a single plain tag: [confirmed].',
                       'cloud': 'Keep my cloud rule.',
                       'local': 'Be brief. Tag each claim once: [confirmed], [likely], [speculation] or [unverified] unless telling a fictonal story when you can tag as [fictonal] once. Prefer simple solutions.'})
        self.assertEqual(got['subscription'], got['cloud'])
        self.assertIn('Keep my custom rule.', got['subscription'])
        self.assertIn('Keep my cloud rule.', got['subscription'])
        self.assertNotIn('Prefix claims with', got['subscription'])
        self.assertNotIn('Tag each claim', got['local'])
        self.assertIn('Prefer simple solutions.', got['local'])
        self.assertIn(FINAL_CHANGELOG, got['subscription'])
        self.assertNotIn(FINAL_CHANGELOG, got['local'])
        self.assertEqual(got['local'].count(TAG_POLICY), 1)
        self.assertEqual(migrate(got), got)

    def test_legacy_cloud_and_subscription_edit_update_shared_prompt(self):
        previous = {'subscription': 'old', 'cloud': 'old', 'local': 'local rule'}
        for key in ['subscription', 'cloud']:
            got = merge_update(previous, {key: 'new'})
            self.assertEqual(got, {'subscription': 'new', 'cloud': 'new', 'local': 'local rule'})

    def test_clear_is_respected(self):
        got = merge_update({'subscription': 'old', 'cloud': 'old'}, {'subscription': '', 'cloud': ''})
        self.assertEqual(got['subscription'], '')
        self.assertEqual(got['cloud'], '')

    def test_divergent_old_clients_keep_both_custom_prompts(self):
        got = merge_update({'subscription': 'old', 'cloud': 'old'}, {'subscription': 'one', 'cloud': 'two'})
        self.assertEqual(got['subscription'], 'one\n\ntwo')
        self.assertEqual(got['subscription'], got['cloud'])


if __name__ == '__main__':
    unittest.main()
