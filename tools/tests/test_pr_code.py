"""Safety, idempotency, status and merge tests for tools/pr_code.py."""

import argparse
import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import pr_code  # noqa: E402


class RegistryTests(unittest.TestCase):
    """The checked-in registry matches SFenton/native-home settings."""

    def test_registry_contract(self):
        repos = {repo["key"]: repo for repo in pr_code.load_registry()}
        app = repos["app"]
        self.assertEqual(app["slug"], "SFenton/native-home")
        self.assertEqual(app["base"], "main")
        self.assertEqual(app["mergeMethod"], "squash")
        self.assertEqual(app["requiredCheck"], "pr-checks")
        preflight_names = [item["name"] for item in app["preflight"]]
        for expected in ("release-notes", "house-scan", "pattern-guard", "mockups-check", "pr-tools-tests"):
            self.assertIn(expected, preflight_names)
        triggers = next(item["when"] for item in app["preflight"] if item["name"] == "pr-tools-tests")
        for expected in ("tools/ci_local.py", "tools/tandem_signoff.py", "tools/tests/test_ci_local.py"):
            self.assertIn(expected, triggers)

    def test_registry_paths_expand_env_without_personal_defaults(self):
        with mock.patch.dict(os.environ, {"NATIVE_HOME_DIR": "/generic/checkout", "T3_WORKTREES_DIR": "/generic/trees"}):
            paths = pr_code._expanded_paths(["${NATIVE_HOME_DIR}", "${T3_WORKTREES_DIR}/native-home", "${UNSET_NATIVE_TEST_PATH}"])
        self.assertEqual(paths, [Path("/generic/checkout"), Path("/generic/trees/native-home")])

    def test_managed_mutations_refuse_but_app_dry_run_is_read_only(self):
        path = Path("/repo")
        args = argparse.Namespace(dry_run=False, allow_managed=False)
        with mock.patch.object(pr_code, "managed_marker", return_value=(True, {})):
            with self.assertRaises(pr_code.PrError) as caught:
                pr_code._managed_guard(path, args)
            self.assertEqual((caught.exception.code, caught.exception.reason), (5, "child_refused"))
            pr_code._managed_guard(path, argparse.Namespace(dry_run=True, allow_managed=False))
            pr_code._managed_guard(path, argparse.Namespace(dry_run=False, allow_managed=True))
            with self.assertRaises(pr_code.PrError):
                pr_code._managed_guard(path, argparse.Namespace(dry_run=True, allow_managed=False), force=True)

    def test_merge_refuses_managed_before_github(self):
        config = {"key": "app", "slug": "SFenton/native-home"}
        args = argparse.Namespace(path=None, branch=None, pr=42, dry_run=False, allow_managed=False)
        with mock.patch.object(pr_code, "_resolve_single_repo", return_value=(config, Path("/repo"))), \
                mock.patch.object(pr_code, "managed_marker", return_value=(True, {})), \
                mock.patch.object(pr_code, "_resolve_pr_number") as github:
            with self.assertRaises(pr_code.PrError) as caught:
                pr_code.pr_merge([config], args, Path("/repo"))
        self.assertEqual(caught.exception.code, 5)
        github.assert_not_called()

    def test_host_registry_merges_by_key(self):
        with TemporaryDirectory() as root:
            first = Path(root) / "first.json"
            second = Path(root) / "second.json"
            first.write_text(json.dumps({
                "repos": [{"key": "app", "slug": "A/B", "base": "main"}]
            }), encoding="utf-8")
            second.write_text(json.dumps({
                "repos": [{"key": "app", "slug": "C/D", "base": "main"}]
            }), encoding="utf-8")
            with mock.patch.dict(os.environ, {
                "SH_PR_REPOS_FILE": str(second)
            }), mock.patch.object(pr_code, "DEFAULT_CONFIG", first):
                repos = pr_code.load_registry()
        self.assertEqual(repos[0]["slug"], "C/D")

    def test_github_remote_normalization(self):
        self.assertEqual(
            pr_code.normalize_github_url("git@github.com:SFenton/native-home.git"),
            "github.com/SFenton/native-home",
        )
        self.assertEqual(
            pr_code.normalize_github_url("https://github.com/SFenton/native-home"),
            "github.com/SFenton/native-home",
        )
        self.assertEqual(
            pr_code.normalize_github_url("ssh://git@github.com:22/SFenton/native-home.git"),
            "github.com/SFenton/native-home",
        )
        self.assertIsNone(pr_code.normalize_github_url("../local-remote"))


class GuardTests(unittest.TestCase):
    """Added secret material, build/ paths and team settings are refused."""

    def result(self, stdout):
        return subprocess.CompletedProcess(["git"], 0, stdout, "")

    def test_rejects_tokens_and_private_keys_built_dynamically(self):
        token = "ghp_" + "a" * 36
        private_key = "-----BEGIN " + "RSA PRIVATE KEY-----"
        api_key = "X-API-Key: " + "k" * 16
        for secret in (token, private_key, api_key):
            with self.subTest(secret=secret[:12]):
                def fake_git(_path, args, **_kwargs):
                    if args[:2] == ["diff", "--name-status"]:
                        return self.result("")
                    return self.result("+++ b/example.txt\n+" + secret + "\n")

                with mock.patch.object(pr_code, "_git", side_effect=fake_git):
                    with self.assertRaises(pr_code.PrError) as caught:
                        pr_code.guard_diff(Path("/repo"), "base")
                self.assertEqual(caught.exception.code, 3)

    def test_rejects_added_build_path_secret_file_and_project_team(self):
        def build_git(_path, args, **_kwargs):
            if args[:2] == ["diff", "--name-status"]:
                return self.result("A\tbuild/out.log\n")
            return self.result("")

        with mock.patch.object(pr_code, "_git", side_effect=build_git):
            with self.assertRaises(pr_code.PrError) as caught:
                pr_code.guard_diff(Path("/repo"), "base")
        self.assertEqual(caught.exception.reason, "build-path")

        def secret_git(_path, args, **_kwargs):
            if args[:2] == ["diff", "--name-status"]:
                return self.result("A\tcredentials.p12\n")
            return self.result("")

        with mock.patch.object(pr_code, "_git", side_effect=secret_git):
            with self.assertRaises(pr_code.PrError) as caught:
                pr_code.guard_diff(Path("/repo"), "base")
        self.assertEqual(caught.exception.reason, "secret-file")

        def team_git(_path, args, **_kwargs):
            if args[:2] == ["diff", "--name-status"]:
                return self.result("M\tapple/project.yml\n")
            return self.result("+++ b/apple/project.yml\n+DEVELOPMENT_TEAM: TEAM\n")

        with mock.patch.object(pr_code, "_git", side_effect=team_git):
            with self.assertRaises(pr_code.PrError) as caught:
                pr_code.guard_diff(Path("/repo"), "base")
        self.assertEqual(caught.exception.reason, "development-team-change")

    def test_allows_clean_diff(self):
        def clean_git(_path, args, **_kwargs):
            if args[:2] == ["diff", "--name-status"]:
                return self.result("M\ttools/example.py\n")
            return self.result("+++ b/tools/example.py\n+print('safe')\n")

        with mock.patch.object(pr_code, "_git", side_effect=clean_git):
            self.assertEqual(
                pr_code.guard_diff(Path("/repo"), "base"), ["diff-clean"]
            )


class PreflightTests(unittest.TestCase):
    """Release-note handling and preflight command resolution."""

    def args(self, **overrides):
        values = {
            "skip_preflight": False,
            "allow_dirty": False,
            "release_note": [],
            "body": None,
            "body_file": None,
        }
        values.update(overrides)
        return argparse.Namespace(**values)

    def test_release_note_validation_and_preservation(self):
        args = self.args(release_note=["Release-Note: Rooms: Adds a command"])
        self.assertEqual(
            pr_code._release_notes(pr_code._effective_body(args, "Existing\n")),
            ["Release-Note: Rooms: Adds a command"],
        )
        with self.assertRaises(pr_code.PrError):
            pr_code._effective_body(
                self.args(release_note=["Release-Note: "]), ""
            )

    def test_body_only_notes_set_in_commits_false_and_warn(self):
        config = {
            "policy": "pr",
            "preflight": [{
                "name": "release-notes",
                "when": ["apple/**"],
                "run": "release-notes",
            }],
        }
        with mock.patch.object(
            pr_code,
            "_run_check_notes",
            side_effect=[
                subprocess.CompletedProcess(["check"], 0, '{"ok": true}\n', ""),
                subprocess.CompletedProcess(["check"], 1, '{"ok": false}\n', "notes missing"),
            ],
        ):
            records, in_commits, warnings = pr_code._preflight(
                Path("/repo"), config, ["apple/Sources/X.swift"], "base",
                "Release-Note: General: Fixed\n", self.args(),
            )
        self.assertFalse(in_commits)
        self.assertEqual(warnings, ["release-notes-body-only"])
        self.assertEqual(records[0]["status"], "ok")

    def test_failed_body_check_is_code_six(self):
        config = {
            "policy": "pr",
            "preflight": [{
                "name": "release-notes",
                "when": ["apple/**"],
                "run": "release-notes",
            }],
        }
        with mock.patch.object(
            pr_code,
            "_run_check_notes",
            side_effect=[
                subprocess.CompletedProcess(["check"], 1, "missing notes\n", ""),
                subprocess.CompletedProcess(["check"], 1, "missing notes\n", ""),
            ],
        ), self.assertRaises(pr_code.PrError) as caught:
            pr_code._preflight(
                Path("/repo"), config, ["apple/Sources/X.swift"], "base", "",
                self.args(),
            )
        self.assertEqual(caught.exception.code, 6)

    def test_python_commands_use_current_interpreter(self):
        config = {
            "policy": "pr",
            "preflight": [{
                "name": "house-scan",
                "when": ["**"],
                "run": ["python3", "tools/house_scan.py"],
            }],
        }
        with mock.patch.object(
            pr_code, "_run",
            return_value=subprocess.CompletedProcess(["check"], 0, "", ""),
        ) as runner:
            records, _, _ = pr_code._preflight(
                Path("/repo"), config, [".agents/README.md"], "base", "",
                self.args(),
            )
        self.assertEqual(records[0]["argv"][0], pr_code.sys.executable)
        self.assertEqual(runner.call_args.args[0][0], pr_code.sys.executable)


class StatusAndMergeTests(unittest.TestCase):
    """Status classification and head-pinned squash merge guards."""

    def test_summarize_checks_and_next_action(self):
        passing = pr_code.summarize_checks(
            [
                {"name": "Repo checks", "status": "COMPLETED", "conclusion": "SUCCESS"},
                {"name": "pr-checks", "status": "COMPLETED", "conclusion": "SUCCESS"},
            ],
            required_check="pr-checks",
        )
        self.assertEqual(passing["overall"], "pass")
        self.assertEqual(passing["requiredGateState"], "pass")
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "OPEN", "isDraft": False, "mergeable": "MERGEABLE"}, passing),
            "ready-to-merge",
        )
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "OPEN", "isDraft": True, "mergeable": "MERGEABLE"}, passing),
            "mark-ready",
        )
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "OPEN", "isDraft": False, "mergeable": "CONFLICTING"}, passing),
            "fix-conflicts",
        )
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "MERGED"}, passing),
            "already-merged",
        )

        missing_gate = pr_code.summarize_checks(
            [{"name": "Repo checks", "status": "COMPLETED", "conclusion": "SUCCESS"}],
            required_check="pr-checks",
        )
        self.assertEqual(missing_gate["overall"], "pending")
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "OPEN", "mergeable": "MERGEABLE"}, missing_gate),
            "wait-for-checks",
        )

        failing = pr_code.summarize_checks(
            [{"name": "pr-checks", "status": "COMPLETED", "conclusion": "FAILURE"}],
            required_check="pr-checks",
        )
        self.assertEqual(failing["overall"], "fail")
        self.assertEqual(
            pr_code.next_action_for_pr({"state": "OPEN", "mergeable": "MERGEABLE"}, failing),
            "fix-checks",
        )

    def test_merge_pins_head_and_verifies_merged_state(self):
        config = {
            "key": "app",
            "slug": "SFenton/native-home",
            "base": "main",
            "policy": "pr",
            "mergeMethod": "squash",
            "requiredCheck": "pr-checks",
            "autoMergeAuthor": "SFenton",
        }
        head = "a" * 40
        open_pr = {
            "number": 42,
            "url": "https://github.com/SFenton/native-home/pull/42",
            "state": "OPEN",
            "isDraft": False,
            "headRefOid": head,
            "author": {"login": "SFenton"},
            "mergeable": "MERGEABLE",
            "mergeStateStatus": "CLEAN",
            "statusCheckRollup": [
                {"name": "pr-checks", "status": "COMPLETED", "conclusion": "SUCCESS"},
            ],
        }
        merged_pr = dict(open_pr, state="MERGED", mergeCommit={"oid": "b" * 40})
        args = argparse.Namespace(path=None, branch=None, pr=42, ready=False, auto=False, dry_run=False)
        calls = []

        def fake_run(argv, **_kwargs):
            calls.append(list(argv))
            if argv[:3] == ["gh", "api", "user"]:
                return subprocess.CompletedProcess(argv, 0, "SFenton\n", "")
            if argv[:3] == ["gh", "pr", "merge"]:
                return subprocess.CompletedProcess(argv, 0, "", "")
            raise AssertionError("unexpected call: %r" % (argv,))

        with mock.patch.object(pr_code, "_resolve_single_repo", return_value=(config, Path("/repo"))), \
                mock.patch.object(pr_code, "_view_pr", side_effect=[open_pr, merged_pr]), \
                mock.patch.object(pr_code, "_run", side_effect=fake_run):
            document, code = pr_code.pr_merge([config], args, Path("/repo"))
        self.assertEqual(code, 0)
        self.assertEqual(document["repos"][0]["action"], "merged")
        self.assertEqual(document["repos"][0]["mergeCommit"], "b" * 40)
        merge_call = calls[-1]
        self.assertIn("--squash", merge_call)
        self.assertIn("--delete-branch", merge_call)
        self.assertIn("--match-head-commit", merge_call)
        self.assertIn(head, merge_call)

    def test_merge_refuses_draft_conflicts_and_pending_checks(self):
        config = {
            "key": "app",
            "slug": "SFenton/native-home",
            "base": "main",
            "policy": "pr",
            "mergeMethod": "squash",
            "requiredCheck": "pr-checks",
            "autoMergeAuthor": "SFenton",
        }
        base_pr = {
            "number": 42,
            "url": "https://github.com/SFenton/native-home/pull/42",
            "state": "OPEN",
            "isDraft": False,
            "headRefOid": "a" * 40,
            "author": {"login": "SFenton"},
            "mergeable": "MERGEABLE",
            "mergeStateStatus": "CLEAN",
            "statusCheckRollup": [
                {"name": "pr-checks", "status": "COMPLETED", "conclusion": "SUCCESS"},
            ],
        }
        args = argparse.Namespace(path=None, branch=None, pr=42, ready=False, auto=False, dry_run=False)
        owner_ok = subprocess.CompletedProcess(["gh"], 0, "SFenton\n", "")

        for overrides, expected_reason in (
            ({"isDraft": True}, "pr-is-draft"),
            ({"mergeable": "CONFLICTING"}, "merge-conflicts"),
            ({"statusCheckRollup": [{"name": "pr-checks", "status": "IN_PROGRESS"}]}, "checks-pending"),
            ({"statusCheckRollup": [{"name": "pr-checks", "status": "COMPLETED", "conclusion": "FAILURE"}]}, "checks-failed"),
        ):
            with self.subTest(expected=expected_reason):
                pr = dict(base_pr, **overrides)
                with mock.patch.object(pr_code, "_resolve_single_repo", return_value=(config, Path("/repo"))), \
                        mock.patch.object(pr_code, "_view_pr", return_value=pr), \
                        mock.patch.object(pr_code, "_run", return_value=owner_ok):
                    with self.assertRaises(pr_code.PrError) as caught:
                        pr_code.pr_merge([config], args, Path("/repo"))
                self.assertEqual(caught.exception.code, 3)
                self.assertEqual(caught.exception.reason, expected_reason)


class SelectionAndRemoteTests(unittest.TestCase):
    """Protected pushes, first-push history, precedence and aggregation."""

    def test_pr_precedence_and_aggregation(self):
        prs = [
            {"state": "MERGED", "number": 3, "mergedAt": "2026-01-01"},
            {"state": "CLOSED", "number": 5},
            {"state": "OPEN", "number": 2},
        ]
        self.assertEqual(pr_code._select_pr(prs)["number"], 2)
        self.assertEqual(pr_code._select_pr(prs[0:2])["number"], 3)
        self.assertEqual(pr_code._aggregate([
            {"action": "planned", "exitCode": 0},
            {"action": "refused", "exitCode": 3},
        ]), ("partial", 1))
        self.assertEqual(pr_code._aggregate([
            {"action": "already-merged", "exitCode": 0},
        ]), ("nothing", 7))

    def test_discover_is_read_only_single_json(self):
        with mock.patch.object(pr_code, "_repo_root", return_value=Path.cwd()), \
                mock.patch.object(pr_code, "_discovery_record", return_value={"action": "discovered", "exitCode": 0}), \
                mock.patch.object(pr_code, "_candidate_paths", return_value=[]):
            document, code = pr_code.discover(pr_code.load_registry(), Path.cwd())
        self.assertEqual(code, 0)
        self.assertEqual(document["schema"], "sh.pr-code/v1")

    def test_safe_push_uses_url_and_not_remote(self):
        args = argparse.Namespace(dry_run=False, allow_protected=True)
        with mock.patch.object(
            pr_code, "_git",
            return_value=subprocess.CompletedProcess(["git"], 0, "", ""),
        ) as runner:
            pr_code._push(Path("/repo"), "origin", "ssh://host/repo", "topic", True, args)
        self.assertEqual(runner.call_args.args[1][1], "ssh://host/repo")

    def test_first_push_missing_tracking_ref_is_not_diverged(self):
        args = argparse.Namespace(dry_run=False, allow_protected=False)
        state = {"head": "b" * 40, "protectedCommonDir": False}

        def fake_git(_path, git_args, **_kwargs):
            if git_args[:2] == ["fetch", "--no-tags"]:
                return subprocess.CompletedProcess(git_args, 0, "", "")
            if git_args[:3] == ["rev-parse", "--verify", "--quiet"]:
                if git_args[3] == "FETCH_HEAD":
                    return subprocess.CompletedProcess(git_args, 0, "a" * 40 + "\n", "")
                return subprocess.CompletedProcess(git_args, 128, git_args[3] + "\n", "")
            if git_args[0] == "rev-list":
                return subprocess.CompletedProcess(git_args, 0, "0\t2\n", "")
            if git_args[0] == "merge-base":
                return subprocess.CompletedProcess(git_args, 0, "a" * 40 + "\n", "")
            raise AssertionError("unexpected git call: %r" % (git_args,))

        with mock.patch.object(pr_code, "_git", side_effect=fake_git):
            history = pr_code._remote_history(
                Path("/repo"), state, "origin",
                "https://github.com/SFenton/native-home.git",
                "main", "t3/new-branch", args,
            )
        self.assertIsNone(history["remoteBranchSha"])
        self.assertEqual(history["ahead"], 2)


if __name__ == "__main__":
    unittest.main()
