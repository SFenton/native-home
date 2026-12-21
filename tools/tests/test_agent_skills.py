"""Public skill parity and delegated-child guards."""

import os
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SKILLS = ROOT / ".agents" / "skills"
CLAUDE = ROOT / ".claude" / "skills"
NEGATIVE = ("Top-level, operator-initiated sessions only; never invoke as a delegated child, inside a managed "
            "tandem worktree, or when the prompt begins with `TANDEM-ROLE:` or a delegated-child header.")


class AgentSkillsTests(unittest.TestCase):
    def test_symlinks_mirror_every_skill(self):
        self.assertEqual({path.name for path in SKILLS.iterdir() if path.is_dir()},
                         {path.name for path in CLAUDE.iterdir() if path.is_symlink()})
        for path in SKILLS.iterdir():
            if not path.is_dir():
                continue
            link = CLAUDE / path.name
            self.assertTrue(link.is_symlink())
            self.assertEqual(os.readlink(link), "../../.agents/skills/" + path.name)
            self.assertEqual(link.resolve(), path.resolve())
            self.assertTrue((link / "SKILL.md").is_file())

    def test_tandem_skills_have_negative_triggers(self):
        for name in ("tandem-delegate", "validate-and-fix"):
            text = (SKILLS / name / "SKILL.md").read_text()
            frontmatter = re.match(r"^---\n(.*?)\n---", text, re.S)
            self.assertIsNotNone(frontmatter)
            self.assertIn("name: " + name, frontmatter.group(1))
            self.assertIn(NEGATIVE, frontmatter.group(1))
            self.assertIn("TANDEM-ROLE:", text)
        retired = "tandem-" + "delegation"
        self.assertFalse((SKILLS / retired).exists())
        self.assertFalse((CLAUDE / retired).exists())

    def test_child_override_and_workflow_exceptions(self):
        agents = (ROOT / "AGENTS.md").read_text()
        self.assertLess(agents.index("## Delegated / Child-Mode Override"), agents.index("## Invariants"))
        for token in ("TANDEM-ROLE:", "tandem-managed.json", "$TANDEM_EVIDENCE_DIR", "no subagents"):
            self.assertIn(token, agents)
        for name in ("change-loop.md", "pull-requests.md"):
            text = (ROOT / ".agents" / "workflow" / name).read_text()
            self.assertIn("TANDEM-ROLE:", text)
            self.assertIn("$TANDEM_EVIDENCE_DIR", text)


if __name__ == "__main__":
    unittest.main()
