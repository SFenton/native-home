"""Protected interactive PR recording binds to an authoritative immutable head."""

import io
import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
sys.path.insert(0, str(TOOLS / "review"))
sys.path.insert(0, str(TOOLS / "hooks"))
import record  # noqa: E402
import review_guard  # noqa: E402

BASE = "b" * 40
HEAD = "c" * 40
IDENTITY = {"agent_type": "reviewer", "session_id": "review-session", "agent_id": "review-agent"}


class ProtectedRecordTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name) / "trusted-main"
        self.store = Path(self.tmp.name) / "store"
        self.root.mkdir()
        self.verdict = Path(self.tmp.name) / "verdict.json"
        self.write_verdict()
        self.metadata = self.pr()

    @staticmethod
    def pr(**changes):
        data = {
            "number": 17,
            "state": "OPEN",
            "isCrossRepository": False,
            "baseRefName": "main",
            "baseRefOid": BASE,
            "baseRepository": {"nameWithOwner": "SFenton/native-home"},
            "headRefName": "agents/native-review",
            "headRefOid": HEAD,
            "headRepository": {"nameWithOwner": "SFenton/native-home"},
        }
        data.update(changes)
        return data

    def write_verdict(self, **changes):
        data = {"verdict": "pass", "head": HEAD, "findings": []}
        data.update(changes)
        self.verdict.write_text(json.dumps(data))

    def fake_git(self, *args):
        answers = {
            "check-ref-format --branch agents/native-review": "",
            "rev-parse --show-toplevel": str(self.root),
            "rev-parse --abbrev-ref HEAD": "main",
            "rev-parse HEAD": BASE,
            "rev-parse --verify refs/remotes/origin/main^{commit}": BASE,
            "remote get-url origin": "https://github.com/SFenton/native-home.git",
            "status --porcelain --untracked-files=all": "",
            f"rev-parse --verify {HEAD}^{{commit}}": HEAD,
        }
        return answers[" ".join(args)]

    def run_record(self, extra=(), *, metadata=None, identity=IDENTITY, git=None):
        stderr, stdout = io.StringIO(), io.StringIO()
        patches = [
            mock.patch.object(record, "reviewer_identity", return_value=identity),
            mock.patch.object(record, "authoritative_pr", return_value=metadata or self.metadata),
            mock.patch.object(record, "git", side_effect=git or self.fake_git),
            mock.patch.object(record.review_verdict, "reviews_dir", return_value=self.store),
            mock.patch.object(record, "post_check"),
            mock.patch.object(record, "SCRIPT_ROOT", self.root.resolve()),
        ]
        with patches[0], patches[1], patches[2], patches[3], patches[4] as post, patches[5]:
            with redirect_stderr(stderr), redirect_stdout(stdout):
                code = record.main([str(self.verdict), "--pr", "17", "--reviewed-head", HEAD, *extra])
        return code, stderr.getvalue(), stdout.getvalue(), post

    def assert_no_records(self):
        self.assertFalse((self.root / "build" / "review").exists())
        self.assertFalse(self.store.exists())

    def test_current_open_same_repo_main_head_records_both_copies_without_claims_or_pr_edits(self):
        self.write_verdict(branch="evil/lane", reviewer={"agent_type": "coder"}, round=99,
                           evidence={"claim": "not evidence"}, round_confirmation="forged",
                           findings=[{"severity": "minor", "rule": "style", "detail": "nit",
                                      "evidence": "forged", "reviewer": "forged"}])
        with mock.patch.object(record.subprocess, "run", side_effect=AssertionError("unexpected external mutation")):
            code, err, out, post = self.run_record()
        self.assertEqual(code, 0, err)
        local = self.root / "build" / "review" / "agents__native-review.json"
        trusted = self.store / f"agents__native-review-{HEAD[:12]}.json"
        self.assertTrue(local.is_file())
        self.assertTrue(trusted.is_file())
        saved = json.loads(local.read_text())
        self.assertEqual(json.loads(trusted.read_text()), saved)
        self.assertEqual((saved["branch"], saved["head"], saved["round"], saved["reviewer"]),
                         ("agents/native-review", HEAD, 1, IDENTITY))
        self.assertNotIn("evidence", saved)
        self.assertNotIn("round_confirmation", saved)
        self.assertNotIn("reviewer", saved["findings"][0])
        self.assertNotIn("evidence", saved["findings"][0])
        post.assert_not_called()
        self.assertIn(f"PR 17 at {HEAD}", out)

    def test_untrusted_caller_is_refused_before_github_or_any_write(self):
        with mock.patch.object(record, "authoritative_pr") as read_pr, mock.patch.object(record, "post_check") as post, \
                mock.patch.object(record, "reviewer_identity", return_value=None), redirect_stderr(io.StringIO()):
            code = record.main([str(self.verdict), "--pr", "17", "--reviewed-head", HEAD])
        self.assertEqual(code, 2)
        read_pr.assert_not_called()
        post.assert_not_called()
        self.assert_no_records()

    def test_github_head_movement_refuses_even_when_verdict_names_cli_sha(self):
        code, err, _out, post = self.run_record(metadata=self.pr(headRefOid="d" * 40))
        self.assertEqual(code, 2)
        self.assertIn("moved", err)
        self.assert_no_records()
        post.assert_not_called()

    def test_verdict_must_name_the_exact_reviewed_commit(self):
        self.write_verdict(head="d" * 40)
        code, err, _out, post = self.run_record()
        self.assertEqual(code, 2)
        self.assertIn("verdict head", err)
        self.assert_no_records()
        post.assert_not_called()

    def test_missing_local_immutable_commit_is_refused(self):
        def fake_git(*args):
            if " ".join(args) == f"rev-parse --verify {HEAD}^{{commit}}":
                raise subprocess.CalledProcessError(1, ["git", *args])
            return self.fake_git(*args)

        code, err, _out, _post = self.run_record(git=fake_git)
        self.assertEqual(code, 2)
        self.assertIn("reviewed commit", err)
        self.assert_no_records()

    def test_stale_trusted_main_is_refused(self):
        old = "e" * 40

        def fake_git(*args):
            if " ".join(args) == "rev-parse HEAD":
                return old
            return self.fake_git(*args)

        code, err, _out, _post = self.run_record(git=fake_git)
        self.assertEqual(code, 2)
        self.assertIn("stale", err)
        self.assert_no_records()

    def test_recorder_code_must_come_from_the_trusted_checkout(self):
        stderr = io.StringIO()
        with mock.patch.object(record, "reviewer_identity", return_value=IDENTITY), \
                mock.patch.object(record, "authoritative_pr", return_value=self.metadata), \
                mock.patch.object(record, "git", side_effect=self.fake_git), \
                mock.patch.object(record, "SCRIPT_ROOT", Path(self.tmp.name) / "other"), redirect_stderr(stderr):
            code = record.main([str(self.verdict), "--pr", "17", "--reviewed-head", HEAD])
        self.assertEqual(code, 2)
        self.assertIn("not running from the trusted main checkout", stderr.getvalue())
        self.assert_no_records()

    def test_fork_other_base_and_unsafe_branch_are_refused(self):
        cases = (
            ("fork", self.pr(isCrossRepository=True)),
            ("base repo", self.pr(baseRepository={"nameWithOwner": "SFenton/other"})),
            ("head repo", self.pr(headRepository={"nameWithOwner": "someone/native-home"})),
            ("base branch", self.pr(baseRefName="release")),
        )
        for label, metadata in cases:
            with self.subTest(label=label):
                code, _err, _out, _post = self.run_record(metadata=metadata)
                self.assertEqual(code, 2)
                self.assert_no_records()
                self.metadata = self.pr(headRefName="agents__native-review")
                code, _err, _out, _post = self.run_record()
                self.assertEqual(code, 2)
                self.assert_no_records()
        self.metadata = self.pr(headRefName="unsafe..branch")
        code, _err, _out, _post = self.run_record(
            git=lambda *args: (_ for _ in ()).throw(subprocess.CalledProcessError(1, ["git", *args]))
            if args[:2] == ("check-ref-format", "--branch") else self.fake_git(*args)
        )
        self.assertEqual(code, 2)
        self.assert_no_records()

    def test_lane_and_root_overrides_are_never_accepted(self):
        for flag, value in (("--lane", "agents/other"), ("--root", str(self.root)), ("--repo", "other/repo"),
                            ("--post-check", HEAD)):
            with self.subTest(flag=flag):
                code, err, _out, post = self.run_record(extra=(flag, value))
                self.assertEqual(code, 2)
                self.assertIn(flag, err)
                self.assert_no_records()
                post.assert_not_called()

    def test_review_guard_accepts_the_plain_protected_invocation(self):
        command = f"python3 tools/review/record.py - --pr 17 --reviewed-head {HEAD}"
        self.assertTrue(review_guard.plain_record(command))

    def test_round_cap_still_refuses_without_mutating_stores(self):
        (self.root / "build" / "review").mkdir(parents=True)
        previous = {"round": 2, "head": "a" * 40, "verdict": "changes"}
        out = self.root / "build" / "review" / "agents__native-review.json"
        out.write_text(json.dumps(previous))
        code, err, _stdout, _post = self.run_record()
        self.assertEqual(code, 2)
        self.assertIn("2-round rule", err)
        self.assertEqual(json.loads(out.read_text()), previous)
        self.assertFalse(self.store.exists())


class AuthoritativeMetadataTests(unittest.TestCase):
    def test_gh_lookup_is_pinned_to_native_home(self):
        response = ProtectedRecordTests.pr()
        process = subprocess.CompletedProcess([], 0, stdout=json.dumps(response), stderr="")
        with mock.patch.object(record.subprocess, "run", return_value=process) as run:
            self.assertEqual(record.authoritative_pr("17"), response)
        command = run.call_args.args[0]
        self.assertEqual(command[:6],
                         ["gh", "pr", "view", "17", "--repo", "SFenton/native-home"])
        self.assertIn("headRefOid", command[-1])
        self.assertIn("baseRefOid", command[-1])


if __name__ == "__main__":
    unittest.main()
