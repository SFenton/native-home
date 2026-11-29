"""Protected interactive PR recording binds to an authoritative immutable head."""

import hashlib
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
IDENTITY = {"agent_type": "reviewer", "session_id": "review-session", "agent_id": "review-agent",
            "provider": "github-copilot"}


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
        main_ref = mock.patch.object(record, "current_main", return_value=BASE)
        self.addCleanup(main_ref.stop)
        self.live_main = main_ref.start()

    @staticmethod
    def pr(**changes):
        data = {
            "number": 17,
            "state": "open",
            "base": {"ref": "main", "sha": BASE, "repo": {"full_name": "SFenton/native-home"}},
            "head": {"ref": "agents/native-review", "sha": HEAD, "repo": {"full_name": "SFenton/native-home"}},
        }
        for key, value in changes.items():
            if key in ("base", "head") and isinstance(value, dict):
                data[key].update(value)
            else:
                data[key] = value
        return data

    def write_verdict(self, **changes):
        data = {"verdict": "pass", "head": HEAD, "findings": []}
        data.update(changes)
        self.verdict.write_text(json.dumps(data))

    def identity(self, **changes):
        data = {**IDENTITY, "pr": "17", "reviewed_head": HEAD,
                "verdict_sha256": hashlib.sha256(self.verdict.read_text().strip().encode()).hexdigest()}
        data.update(changes)
        return data

    def fake_git(self, *args):
        answers = {
            "check-ref-format --branch agents/native-review": "",
            "rev-parse --show-toplevel": str(self.root),
            "rev-parse --abbrev-ref HEAD": "HEAD",
            "rev-parse HEAD": BASE,
            "rev-parse --verify refs/remotes/origin/main^{commit}": BASE,
            "remote get-url origin": "https://github.com/SFenton/native-home.git",
            "status --porcelain --untracked-files=all": "",
            f"rev-parse --verify {HEAD}^{{commit}}": HEAD,
        }
        return answers[" ".join(args)]

    def run_record(self, extra=(), *, metadata=None, identity=None, git=None):
        stderr, stdout = io.StringIO(), io.StringIO()
        sealed_identity = self.identity() if identity is None else identity
        patches = [
            mock.patch.object(record, "reviewer_identity", return_value=sealed_identity),
            mock.patch.object(record, "authoritative_pr", return_value=metadata or self.metadata),
            mock.patch.object(record, "git", side_effect=git or self.fake_git),
            mock.patch.object(record.review_verdict, "reviews_dir", return_value=self.store),
            mock.patch.object(record, "post_check"),
            mock.patch.object(record, "SCRIPT_ROOT", self.root.resolve()),
            mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())),
        ]
        with patches[0], patches[1], patches[2], patches[3], patches[4] as post, patches[5], patches[6]:
            with redirect_stderr(stderr), redirect_stdout(stdout):
                code = record.main(["-", "--pr", "17", "--reviewed-head", HEAD, *extra])
        return code, stderr.getvalue(), stdout.getvalue(), post

    def assert_no_records(self):
        self.assertFalse((self.root / "build" / "review").exists())
        self.assertFalse(self.store.exists())

    def test_current_open_same_repo_main_head_records_both_copies_without_claims_or_pr_edits(self):
        self.write_verdict(branch="evil/lane", reviewer={"agent_type": "coder"}, round=99,
                           evidence={"claim": "not evidence"}, round_confirmation="forged",
                           findings=[{"severity": "minor", "rule": "style", "detail": "nit",
                                      "evidence": "forged", "reviewer": "forged"}])
        with mock.patch.object(record.subprocess, "run", side_effect=AssertionError("unexpected external mutation")), \
                mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())):
            code, err, out, post = self.run_record()
        self.assertEqual(code, 0, err)
        local = self.root / "build" / "review" / "agents__native-review.json"
        trusted = self.store / f"agents__native-review-{HEAD[:12]}.json"
        self.assertTrue(local.is_file())
        self.assertTrue(trusted.is_file())
        saved = json.loads(local.read_text())
        self.assertEqual(json.loads(trusted.read_text()), saved)
        self.assertEqual((saved["branch"], saved["head"], saved["round"], saved["reviewer"]),
                         ("agents/native-review", HEAD, 1, self.identity()))
        self.assertNotIn("evidence", saved)
        self.assertNotIn("round_confirmation", saved)
        self.assertNotIn("reviewer", saved["findings"][0])
        self.assertNotIn("evidence", saved["findings"][0])
        post.assert_not_called()
        self.assertIn(f"PR 17 at {HEAD}", out)

    def test_untrusted_caller_is_refused_before_github_or_any_write(self):
        with mock.patch.object(record, "authoritative_pr") as read_pr, mock.patch.object(record, "post_check") as post, \
                mock.patch.object(record, "reviewer_identity", return_value=None), \
                mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())), redirect_stderr(io.StringIO()):
            code = record.main(["-", "--pr", "17", "--reviewed-head", HEAD])
        self.assertEqual(code, 2)
        read_pr.assert_not_called()
        post.assert_not_called()
        self.assert_no_records()

    def test_github_head_movement_refuses_even_when_verdict_names_cli_sha(self):
        code, err, _out, post = self.run_record(metadata=self.pr(head={"sha": "d" * 40}))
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

    def test_pr_base_snapshot_is_not_authority_for_current_main(self):
        """Fails if: a historical pull-request base can authorize a stale local trusted checkout."""
        self.live_main.return_value = "e" * 40
        code, err, _, _ = self.run_record()
        self.assertEqual(code, 2)
        self.assertIn("stale", err)
        self.assert_no_records()
        self.live_main.return_value = BASE
        code, err, _, _ = self.run_record(metadata=self.pr(base={"sha": "a" * 40}))
        self.assertEqual(code, 0, err)

    def test_recorder_code_must_come_from_the_trusted_checkout(self):
        stderr = io.StringIO()
        with mock.patch.object(record, "reviewer_identity", return_value=self.identity()), \
                mock.patch.object(record, "authoritative_pr", return_value=self.metadata), \
                mock.patch.object(record, "git", side_effect=self.fake_git), \
                mock.patch.object(record, "SCRIPT_ROOT", Path(self.tmp.name) / "other"), \
                mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())), redirect_stderr(stderr):
            code = record.main(["-", "--pr", "17", "--reviewed-head", HEAD])
        self.assertEqual(code, 2)
        self.assertIn("not running from the trusted main checkout", stderr.getvalue())
        self.assert_no_records()

    def test_fork_other_base_and_unsafe_branch_are_refused(self):
        cases = (
            ("missing head", self.pr(head={"repo": None})),
            ("base repo", self.pr(base={"repo": {"full_name": "SFenton/other"}})),
            ("fork", self.pr(head={"repo": {"full_name": "someone/native-home"}})),
            ("base branch", self.pr(base={"ref": "release"})),
        )
        for label, metadata in cases:
            with self.subTest(label=label):
                code, _err, _out, _post = self.run_record(metadata=metadata)
                self.assertEqual(code, 2)
                self.assert_no_records()
        self.metadata = self.pr(head={"ref": "agents__native-review"})
        code, _err, _out, _post = self.run_record()
        self.assertEqual(code, 2)
        self.assert_no_records()
        self.metadata = self.pr(head={"ref": "unsafe..branch"})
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

    def test_pinned_mode_requires_stamped_copilot_provider_and_agent_id_before_github(self):
        for identity in ({**self.identity(), "provider": "claude"}, {**self.identity(), "provider": ""},
                         {**self.identity(), "agent_id": ""}, {**self.identity(), "agent_id": 123},
                         {k: v for k, v in self.identity().items() if k != "provider"}):
            with self.subTest(identity=identity):
                with mock.patch.object(record, "reviewer_identity", return_value=identity), \
                        mock.patch.object(record, "authoritative_pr") as read_pr, \
                        mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())), \
                        redirect_stderr(io.StringIO()):
                    code = record.main(["-", "--pr", "17", "--reviewed-head", HEAD])
                self.assertEqual(code, 2)
                read_pr.assert_not_called()
                self.assert_no_records()

    def test_pinned_mode_looks_up_identity_with_exact_trusted_checkout_cwd(self):
        with mock.patch.object(record, "reviewer_identity", return_value=self.identity()) as identity, \
                mock.patch.object(record, "authoritative_pr", return_value=self.metadata), \
                mock.patch.object(record, "git", side_effect=self.fake_git), \
                mock.patch.object(record, "SCRIPT_ROOT", self.root.resolve()), \
                mock.patch.object(record.review_verdict, "reviews_dir", return_value=self.store), \
                mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())), \
                redirect_stdout(io.StringIO()):
            self.assertEqual(record.main(["-", "--pr", "17", "--reviewed-head", HEAD]), 0)
        identity.assert_called_once_with(cwd=str(self.root.resolve()), exact_cwd=True)

    def test_pinned_mode_requires_exact_seal_match_before_github(self):
        invalid = (
            self.identity(pr="18"),
            self.identity(reviewed_head="d" * 40),
            self.identity(verdict_sha256="0" * 64),
            {key: value for key, value in self.identity().items() if key != "pr"},
            {key: value for key, value in self.identity().items() if key != "reviewed_head"},
            {key: value for key, value in self.identity().items() if key != "verdict_sha256"},
        )
        for identity in invalid:
            with self.subTest(identity=identity):
                with mock.patch.object(record, "reviewer_identity", return_value=identity), \
                        mock.patch.object(record, "authoritative_pr") as read_pr, \
                        mock.patch.object(record.sys, "stdin", io.StringIO(self.verdict.read_text())), \
                        redirect_stderr(io.StringIO()) as stderr:
                    code = record.main(["-", "--pr", "17", "--reviewed-head", HEAD])
                self.assertEqual(code, 2)
                self.assertIn("does not seal", stderr.getvalue())
                read_pr.assert_not_called()
                self.assert_no_records()

    def test_digest_uses_the_trimmed_stdin_payload(self):
        text = "\n  " + self.verdict.read_text() + "\n\t"
        with mock.patch.object(record, "reviewer_identity", return_value=self.identity()) as identity, \
                mock.patch.object(record, "authoritative_pr", return_value=self.metadata), \
                mock.patch.object(record, "git", side_effect=self.fake_git), \
                mock.patch.object(record, "SCRIPT_ROOT", self.root.resolve()), \
                mock.patch.object(record.review_verdict, "reviews_dir", return_value=self.store), \
                mock.patch.object(record.sys, "stdin", io.StringIO(text)), redirect_stdout(io.StringIO()):
            self.assertEqual(record.main(["-", "--pr", "17", "--reviewed-head", HEAD]), 0)
        identity.assert_called_once()

    def test_legacy_record_refuses_a_copilot_stamp_before_writes(self):
        def legacy_git(*args):
            return {
                "rev-parse --abbrev-ref HEAD": "main",
                "rev-parse --show-toplevel": str(self.root),
                "rev-parse HEAD": BASE,
            }[" ".join(args)]

        with mock.patch.object(record, "reviewer_identity", return_value=self.identity()) as identity, \
                mock.patch.object(record, "git", side_effect=legacy_git) as git_call, redirect_stderr(io.StringIO()) as stderr:
            code = record.main([str(self.verdict)])
        self.assertEqual(code, 2)
        self.assertIn("valid only with --pr --reviewed-head", stderr.getvalue())
        identity.assert_called_once()
        self.assertTrue(git_call.called)
        self.assertFalse((self.root / "build" / "review").exists())

    def test_post_check_publication_does_not_consume_a_reviewer_stamp(self):
        with mock.patch.object(record, "post_check_for", return_value=0) as publish, \
                mock.patch.object(record, "reviewer_identity") as identity:
            self.assertEqual(record.main(["--post-check", HEAD, "--repo", "SFenton/native-home"]), 0)
        publish.assert_called_once_with(HEAD, "SFenton/native-home")
        identity.assert_not_called()

    def test_pinned_mode_rejects_a_verdict_file_before_reading_it(self):
        with mock.patch.object(record, "reviewer_identity") as identity, redirect_stderr(io.StringIO()) as stderr:
            code = record.main([str(self.verdict), "--pr", "17", "--reviewed-head", HEAD])
        self.assertEqual(code, 2)
        self.assertIn("only on stdin", stderr.getvalue())
        identity.assert_not_called()
        self.assert_no_records()

    def test_review_guard_accepts_the_plain_protected_invocation(self):
        command = (f"python3 tools/review/record.py --pr 17 --reviewed-head {HEAD} <<'VERDICT'\n"
                   f"{self.verdict.read_text()}\nVERDICT")
        self.assertTrue(review_guard.plain_record(command))

    def test_native_hook_and_recorder_agree_without_touching_live_store_or_github(self):
        """Fails if: the real hook seals a different payload from what the detached-base recorder verifies."""
        text = self.verdict.read_text()
        command = f"python3 tools/review/record.py --pr 17 --reviewed-head {HEAD} <<'END'\n{text}\nEND"
        event = {"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": command},
                 "cwd": str(self.root.resolve()), "agent_id": "child", "parent_agent_id": "parent",
                 "agent_type": "reviewer", "session_id": "child-session"}
        mailbox = self.root.parent / "test-stamp"
        read_identity = record.reviewer_identity
        with mock.patch.dict("os.environ", {"COPILOT_CLI": "1"}, clear=True), \
                mock.patch.object(review_guard, "IDENT_PATH", mailbox), \
                mock.patch.object(record, "reviewer_identity", side_effect=lambda **kw: read_identity(mailbox, **kw)), \
                mock.patch.object(record, "authoritative_pr", return_value=self.metadata), \
                mock.patch.object(record, "git", side_effect=self.fake_git), \
                mock.patch.object(record, "SCRIPT_ROOT", self.root.resolve()), \
                mock.patch.object(record.review_verdict, "reviews_dir", return_value=self.store), \
                mock.patch.object(record, "post_check", side_effect=AssertionError("unexpected live check")):
            self.assertIsNone(review_guard.reason(event))
            with mock.patch.object(sys, "stdin", io.StringIO(text + "\n")), redirect_stdout(io.StringIO()):
                self.assertEqual(record.main(["--pr", "17", "--reviewed-head", HEAD]), 0)
            self.assertTrue(record.review_verdict.has_pass(HEAD, self.store))
            self.assertFalse(record.review_verdict.has_pass(BASE, self.store))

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
        self.assertEqual(command, ["gh", "api", "--hostname", "github.com", "repos/SFenton/native-home/pulls/17"])


class StampedIdentityTests(unittest.TestCase):
    def test_provider_comes_only_from_stamp_and_exact_cwd_is_available_for_pinned_mode(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            child = root / "child"
            child.mkdir()
            stamp = root / "identity.json"
            now = 1234.0
            data = {"agent_type": "reviewer", "session_id": "session-stamped",
                    "agent_id": "agent-stamped", "provider": "github-copilot",
                    "cwd": str(root), "at": now, "pr": "17", "reviewed_head": HEAD,
                    "verdict_sha256": "a" * 64}
            stamp.write_text(json.dumps(data))
            identity = record.reviewer_identity(stamp, now=now, cwd=str(root), exact_cwd=True)
            self.assertEqual(identity, {"agent_type": "reviewer", "session_id": "session-stamped",
                                        "agent_id": "agent-stamped", "provider": "github-copilot",
                                        "pr": "17", "reviewed_head": HEAD, "verdict_sha256": "a" * 64})
            self.assertIsNone(record.reviewer_identity(stamp, now=now, cwd=str(child), exact_cwd=True))
            data["agent_id"] = 123
            stamp.write_text(json.dumps(data))
            self.assertEqual(record.reviewer_identity(stamp, now=now, cwd=str(root), exact_cwd=True)["agent_id"], "")

    def test_session_environment_does_not_replace_or_supply_stamped_provider(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stamp = root / "identity.json"
            now = 1234.0
            stamp.write_text(json.dumps({"agent_type": "reviewer", "session_id": "stamped",
                                         "agent_id": "agent", "cwd": str(root), "at": now}))
            with mock.patch.dict("os.environ", {"COPILOT_AGENT_SESSION_ID": "environment-value"}):
                identity = record.reviewer_identity(stamp, now=now, cwd=str(root), exact_cwd=True)
            self.assertNotIn("provider", identity)
            self.assertEqual(identity["session_id"], "stamped")


if __name__ == "__main__":
    unittest.main()
