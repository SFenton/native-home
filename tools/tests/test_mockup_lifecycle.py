"""Mockup catalog lifecycle rules in ``tools/mockups_check.py``."""

import os
import sys
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import mockups_check  # noqa: E402


class CatalogRuleTests(unittest.TestCase):
    def setUp(self):
        patch = mock.patch.dict(os.environ)  # CI sets GITHUB_BASE_REF and GITHUB_HEAD_REF in every PR step
        patch.start()
        self.addCleanup(patch.stop)
        os.environ.pop("GITHUB_BASE_REF", None)
        os.environ.pop("GITHUB_HEAD_REF", None)
        mockups_check.problems.clear()

    def test_decided_needs_no_decision_link_and_superseded_a_successor(self):
        mockups_check.check_status({"id": "a", "status": "decided"})
        mockups_check.check_status({"id": "b", "status": "decided", "decision": "PR #12"})
        self.assertEqual(mockups_check.problems, [])
        mockups_check.check_status({"id": "e", "status": "decided", "decision": ".agents/design/no-such-doc.md"})
        mockups_check.check_status({"id": "c", "status": "superseded"})
        mockups_check.check_status({"id": "d", "status": "wat"})
        self.assertEqual(len(mockups_check.problems), 3)
        self.assertTrue(any("e decision" in p for p in mockups_check.problems))

    def test_in_flight_on_main_or_a_deleted_branch_fails(self):
        mockups_check.check_in_flight({"id": "a", "inFlight": {"branch": "main"}})
        self.assertEqual(len(mockups_check.problems), 1)
        with mock.patch.object(mockups_check, "vcs", side_effect=lambda *a: (0, "") if a[:1] == ("rev-parse",) and "origin/main" in a else (1, "")):
            mockups_check.check_in_flight({"id": "b", "inFlight": {"branch": "claude/gone"}})
        self.assertTrue(any("deleted from origin" in p for p in mockups_check.problems))

    def test_in_flight_merged_branch_fails_and_open_branch_passes(self):
        def vcs(*a):
            if a[0] in ("config", "symbolic-ref"):
                return 1, ""
            if a[0] == "rev-parse":
                return 0, "sha"
            if a[0] == "merge-base":
                return (0, "") if a[-2] == "origin/claude/merged" else (1, "")
            return 0, "+ abc"  # cherry: one commit not on main
        with mock.patch.object(mockups_check, "vcs", side_effect=vcs):
            mockups_check.check_in_flight({"id": "m", "inFlight": {"branch": "claude/merged"}})
            self.assertEqual(len(mockups_check.problems), 1)
            mockups_check.check_in_flight({"id": "o", "inFlight": {"branch": "claude/open"}})
        self.assertEqual(len(mockups_check.problems), 1)

    def test_squash_merged_branch_fails(self):
        def vcs(*a):
            if a[0] in ("config", "symbolic-ref"):
                return 1, ""  # no recorded base, no remote default: origin/main
            if a[0] == "rev-parse" and a[-1].endswith("^{tree}"):
                return 0, "tree123"
            if a[0] == "rev-parse":
                return 0, "sha"
            if a[0] == "merge-base":
                return 1, ""
            if a[0] == "cherry":
                return 0, "+ abc"
            return 0, "tree123\n"  # merge-tree: the merge result is origin/main's own tree
        with mock.patch.object(mockups_check, "vcs", side_effect=vcs), mock.patch.object(mockups_check.subprocess, "run", side_effect=OSError):
            mockups_check.check_in_flight({"id": "sq", "inFlight": {"branch": "claude/squashed"}})
        self.assertTrue(any("squash" in p for p in mockups_check.problems))

    def test_in_flight_equal_to_the_head_branch_fails(self):
        entry = {"id": "h", "inFlight": {"branch": "claude/mine"}}
        with mock.patch.dict(os.environ, {"GITHUB_HEAD_REF": "claude/mine"}):
            mockups_check.check_in_flight(entry)
        self.assertTrue(any("own head branch" in p for p in mockups_check.problems))

    def test_head_falls_back_to_the_checked_out_branch(self):
        def vcs(*a):
            return (0, "claude/mine") if a[:2] == ("rev-parse", "--abbrev-ref") else (0, "sha")
        env = {k: v for k, v in os.environ.items() if k != "GITHUB_HEAD_REF"}
        with mock.patch.dict(os.environ, env, clear=True), mock.patch.object(mockups_check, "vcs", side_effect=vcs):
            mockups_check.check_in_flight({"id": "h", "inFlight": {"branch": "claude/mine"}})
        self.assertTrue(any("own head branch" in p for p in mockups_check.problems))

    def test_head_on_the_workflow_base_passes(self):
        """A PR from another branch into claude/uikit-port, with an unmerged marker for a third branch, is clean."""
        calls = []

        def vcs(*a):
            calls.append(a)
            if a[0] in ("config", "symbolic-ref"):
                return 1, ""
            if a[0] == "merge-base":
                return 1, ""
            if a[0] == "merge-tree":
                return 0, "mergedtree"
            return (0, "+ abc") if a[0] == "cherry" else (0, "sha")
        env = {"GITHUB_HEAD_REF": "claude/other", "GITHUB_BASE_REF": "claude/uikit-port"}
        with mock.patch.dict(os.environ, env), mock.patch.object(mockups_check, "vcs", side_effect=vcs), \
                mock.patch.object(mockups_check.subprocess, "run", side_effect=OSError):
            mockups_check.check_in_flight({"id": "o", "inFlight": {"branch": "claude/open"}})
            self.assertEqual(mockups_check.base_ref(), "origin/claude/uikit-port")
        self.assertEqual(mockups_check.problems, [])
        self.assertIn(("merge-base", "--is-ancestor", "origin/claude/open", "origin/claude/uikit-port"), calls)

    def test_missing_base_ref_falls_back_to_main(self):
        with mock.patch.dict(os.environ, {"GITHUB_BASE_REF": "gone"}), mock.patch.object(mockups_check, "vcs", return_value=(1, "")):
            self.assertEqual(mockups_check.base_ref(), "origin/main")

    def test_local_base_is_the_recorded_sh_base_then_the_remote_default_then_main(self):
        def vcs(recorded, default):
            def run(*a):
                if a[:2] == ("rev-parse", "--abbrev-ref"):
                    return 0, "agents/x"
                if a[0] == "config":
                    return (0, recorded) if recorded else (1, "")
                if a[0] == "symbolic-ref":
                    return (0, default) if default else (1, "")
                return 1, ""
            return run
        for recorded, default, want in (("origin/claude/uikit-port", "origin/main", "origin/claude/uikit-port"),
                                        ("", "origin/claude/uikit-port", "origin/claude/uikit-port"),
                                        ("", "", "origin/main")):
            with mock.patch.object(mockups_check, "vcs", side_effect=vcs(recorded, default)):
                self.assertEqual(mockups_check.base_ref(), want)

    def test_declared_sources_reads_strings_and_objects(self):
        text = "x({ source: ['apple/A.swift', { path: '.agents/b.md', note: '(n)' }], spec: ['.agents/c.md'] })"
        self.assertEqual(mockups_check.declared_sources(text), ["apple/A.swift", ".agents/b.md"])


if __name__ == "__main__":
    unittest.main()
