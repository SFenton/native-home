import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

class ActivityVocabularyTests(unittest.TestCase):
    def test_native_activity_has_no_legacy_fault_or_domain_words(self):
        model = ROOT / 'apple/Sources/FentonActivityModel'
        for path in [model / 'ActivityAttention.swift', model / 'HomeActivityState.swift', model / 'ActivityCard.swift']:
            text = path.read_text()
            if path.name == 'HomeActivityFixtures.swift':
                continue
            self.assertNotIn('taskId', text, path.name)
            self.assertNotIn('fault.', text, path.name)
            self.assertNotIn('navigation.stuck', text, path.name)
        for path in (ROOT / 'apple/Sources/HassCore/Push').glob('*.swift'):
            self.assertNotIn('hasPrefix("camera.")', path.read_text(), path.name)

if __name__ == '__main__':
    unittest.main()
