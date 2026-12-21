"""Tests for deterministic tandem verdict parsing."""

import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import tandem_signoff  # noqa: E402


class SignoffTests(unittest.TestCase):
    """Sign-off unanimity and exit precedence are deterministic."""

    def file(self, root, name, text):
        path = Path(root) / name
        path.write_text(text, encoding="utf-8")
        return path

    def test_wrappers_and_last_nonempty_line(self):
        with TemporaryDirectory() as root:
            one = self.file(root, "one.txt", "noise\n**SIGN-OFF: APPROVED**\n\n")
            two = self.file(root, "two.txt", "__SIGN-OFF: APPROVED__\n")
            document, code = tandem_signoff.check("signoff", [one, two], repo_dir=Path(root))
        self.assertEqual(code, 0)
        self.assertTrue(document["unanimous"])
        self.assertEqual(document["status"], "approved")

    def test_missing_precedes_changes_requested(self):
        with TemporaryDirectory() as root:
            one = self.file(root, "one.txt", "SIGN-OFF: CHANGES-REQUESTED\n")
            two = self.file(root, "two.txt", "SIGN-OFF: approved\n")
            document, code = tandem_signoff.check("signoff", [one, two], repo_dir=Path(root))
        self.assertEqual(code, 2)
        self.assertEqual(document["status"], "missing")

    def test_changes_requested_and_unreadable(self):
        with TemporaryDirectory() as root:
            one = self.file(root, "one.txt", "SIGN-OFF: APPROVED\n")
            two = self.file(root, "two.txt", "SIGN-OFF: CHANGES_REQUESTED\n")
            document, code = tandem_signoff.check("signoff", [one, two], repo_dir=Path(root))
            self.assertEqual(code, 1)
            self.assertFalse(document["unanimous"])
            missing, missing_code = tandem_signoff.check(
                "signoff", [one, Path(root) / "missing"], repo_dir=Path(root)
            )
        self.assertEqual(missing_code, 2)
        self.assertEqual(missing["status"], "missing")

    def test_lite_and_minimum_in_ledger(self):
        with TemporaryDirectory() as root:
            one = self.file(root, "one", "SIGN-OFF: APPROVED\n")
            ledger = Path(root) / "nested" / "ledger.json"
            document, code = tandem_signoff.check("signoff", [one], min_files=1, ledger=ledger,
                                                   phase=2, round_number=1, repo_dir=Path(root))
            self.assertEqual(code, 0)
            self.assertEqual(document["minFiles"], 1)
            data = json.loads(ledger.read_text())
            self.assertEqual(data["schema"], "tandem-ledger/v1")
            self.assertEqual(data["rounds"][0]["minFiles"], 1)
            tandem_signoff.check("signoff", [one], min_files=1, ledger=ledger, repo_dir=Path(root))
            self.assertEqual(len(json.loads(ledger.read_text())["rounds"]), 2)


class ValidationTests(unittest.TestCase):
    """Validation requires one or more final verdicts and blockers for failures."""

    def test_pass_and_fail_aliases(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "validation.txt"
            path.write_text("`VALIDATION: GREEN`\n", encoding="utf-8")
            document, code = tandem_signoff.check("validation", [path], repo_dir=Path(root))
            self.assertEqual(code, 0)
            self.assertEqual(document["status"], "pass")
            path.write_text("VALIDATION: RED\n", encoding="utf-8")
            document, code = tandem_signoff.check("validation", [path], repo_dir=Path(root))
            self.assertEqual(code, 2)
            self.assertEqual(document["status"], "missing")

    def test_multiple_files_and_blockers(self):
        with TemporaryDirectory() as root:
            one = Path(root) / "one"
            two = Path(root) / "two"
            one.write_text("VALIDATION: PASS\n", encoding="utf-8")
            two.write_text("VALIDATION: PASS\n", encoding="utf-8")
            document, code = tandem_signoff.check("validation", [one, two], repo_dir=Path(root))
            self.assertEqual(code, 0)
            two.write_text("NIT: optional\nOUT-OF-SCOPE: later\nBLOCKER: V1 broken\nVALIDATION: FAIL\n")
            document, code = tandem_signoff.check("validation", [one, two], repo_dir=Path(root))
            self.assertEqual(code, 1)
            self.assertEqual(document["status"], "fail")
            self.assertEqual([item["severity"] for item in document["findings"]], ["NIT", "OUT-OF-SCOPE", "BLOCKER"])
            self.assertEqual(document["findings"][-1]["line"], 3)

    def test_passing_terminal_with_blocker_is_malformed(self):
        for kind, terminal in (("validation", "VALIDATION: PASS"), ("signoff", "SIGN-OFF: APPROVED"),
                               ("diagnosis", "ROOT-CAUSE: PROVEN")):
            with self.subTest(kind=kind), TemporaryDirectory() as root:
                bad = Path(root) / "bad"
                bad.write_text("BLOCKER: N1 unresolved\n" + terminal)
                good = Path(root) / "good"
                good.write_text(terminal)
                document, code = tandem_signoff.check(kind, [good, bad], repo_dir=Path(root))
                self.assertEqual((code, document["status"]), (2, "malformed"))
                self.assertFalse(document["unanimous"])
                self.assertIn(str(bad), document["reason"])

    def test_blocker_in_a_different_file_does_not_contradict_a_passing_file(self):
        with TemporaryDirectory() as root:
            one, two = Path(root) / "one", Path(root) / "two"
            one.write_text("BLOCKER: N1 unresolved\nSIGN-OFF: CHANGES_REQUESTED")
            two.write_text("SIGN-OFF: APPROVED")
            document, code = tandem_signoff.check("signoff", [one, two], repo_dir=Path(root))
        self.assertEqual((code, document["status"]), (1, "changes_requested"))

    def test_json_schema(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "result"
            path.write_text("VALIDATION: PASS\n", encoding="utf-8")
            document, _ = tandem_signoff.check("validation", [path], repo_dir=Path(root))
        encoded = json.loads(json.dumps(document))
        self.assertEqual(encoded["schema"], "tandem-signoff/v1")

    def test_cli_explicit_unmanaged_repo_dir_overrides_current_checkout(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "verdict"
            path.write_text("VALIDATION: PASS\n")
            command = [sys.executable, str(Path(tandem_signoff.__file__)), "check", "--kind", "validation",
                       "--repo-dir", root, "--json", str(path)]
            result = subprocess.run(command, cwd=Path.cwd(), capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["status"], "pass")


class DiagnosisAndRoleTests(unittest.TestCase):
    """Shared exit codes, marker refusal and shell recovery."""

    def git(self, root, *args):
        return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=True).stdout.strip()

    def repo(self, root):
        root = Path(root)
        (root / "Package.swift").touch()
        self.git(root, "init", "-q")
        self.git(root, "config", "user.email", "test@example.test")
        self.git(root, "config", "user.name", "Test")
        self.git(root, "add", "Package.swift")
        self.git(root, "commit", "-qm", "initial")
        return root

    def marker(self, root, env_path=None):
        path = Path(self.git(root, "rev-parse", "--git-dir"))
        if not path.is_absolute():
            path = root / path
        marker = {"schema": "tandem-managed/v1", "repo": "native"}
        if env_path:
            marker["envShellPath"] = str(env_path)
        (path / "tandem-managed.json").write_text(json.dumps(marker))
        return marker

    def test_diagnosis_cap_and_malformed(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "verdict"
            for terminal, expected in (("PROVEN", (0, "proven")), ("UNPROVEN", (1, "unproven")),
                                       ("REROUTE", (3, "reroute")), ("INVALID", (2, "missing"))):
                path.write_text("ROOT-CAUSE: " + terminal)
                document, code = tandem_signoff.check("diagnosis", [path], repo_dir=Path(root))
                self.assertEqual((code, document["status"]), expected)
            path.write_text("ROOT-CAUSE: UNPROVEN")
            document, code = tandem_signoff.check("diagnosis", [path], round_number=3, repo_dir=Path(root))
            self.assertEqual((code, document["status"]), (3, "cap_reached"))

    def test_role_foreign_env_marker_and_shell(self):
        with TemporaryDirectory() as root, mock.patch.dict(os.environ, {}, clear=True):
            path = Path(root)
            document, _ = tandem_signoff.role(path)
            self.assertEqual(document["role"], "foreign-repo")
            self.repo(path)
            self.assertEqual(tandem_signoff.role(path)[0]["role"], "orchestrator")
            os.environ["TANDEM_RUN"] = "run"
            self.assertEqual(tandem_signoff.role(path)[0]["role"], "child")
            del os.environ["TANDEM_RUN"]
            env = path / "env file.sh"
            env.touch()
            self.marker(path, env)
            document, _ = tandem_signoff.role(path, shell=True)
            self.assertEqual(document["schema"], "tandem-role/v1")
            self.assertEqual(document["role"], "child")
            self.assertTrue(document["managed"])
            self.assertEqual(document["shell"], 'source "%s"' % env)
            self.assertEqual(document["marker"]["schema"], "tandem-managed/v1")

    def test_managed_refusal_and_explicit_override(self):
        with TemporaryDirectory() as root:
            path = self.repo(root)
            self.marker(path)
            verdict = path / "verdict"
            verdict.write_text("SIGN-OFF: APPROVED")
            document, code = tandem_signoff.check("signoff", [verdict], min_files=1, repo_dir=path)
            self.assertEqual((code, document["status"]), (5, "child_refused"))
            document, code = tandem_signoff.check("signoff", [verdict], min_files=1, repo_dir=path, allow_managed=True)
            self.assertEqual(code, 0)

    def test_marker_existence_alone_refuses_even_without_readable_contents(self):
        with TemporaryDirectory() as root:
            path = self.repo(root)
            self.marker(path)
            git_dir = Path(self.git(path, "rev-parse", "--git-dir"))
            if not git_dir.is_absolute():
                git_dir = path / git_dir
            (git_dir / "tandem-managed.json").write_text("")
            verdict = path / "verdict"
            verdict.write_text("SIGN-OFF: APPROVED")
            with mock.patch("sys.stderr"):
                document, code = tandem_signoff.check("signoff", [verdict], min_files=1, repo_dir=path)
            self.assertEqual((code, document["status"]), (5, "child_refused"))

    def test_sha_aliases_prefix_full_missing_mismatch_and_dirty(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "checkout"
            path.mkdir()
            self.repo(path)
            head = self.git(path, "rev-parse", "HEAD")
            outside = Path(root) / "verdict"
            for line in ("TANDEM-SHA: " + head, "TANDEM-SHA: native=" + head[:9],
                         "TANDEM-SHAS: native=" + head[:9]):
                outside.write_text(line + "\nVALIDATION: PASS\n")
                document, code = tandem_signoff.check("validation", [outside], repo_dir=path, check_shas=True)
                self.assertEqual(code, 0, document)
            outside.write_text("TANDEM-SHA: studio=" + head + "\nVALIDATION: PASS\n")
            self.assertEqual(tandem_signoff.check("validation", [outside], repo_dir=path, check_shas=True)[1], 4)
            outside.write_text("TANDEM-SHA: " + "0" * 40 + "\nVALIDATION: PASS\n")
            self.assertEqual(tandem_signoff.check("validation", [outside], repo_dir=path, check_shas=True)[1], 4)
            outside.write_text("TANDEM-SHA: " + head + "\nVALIDATION: PASS\n")
            (path / "dirty").touch()
            self.assertEqual(tandem_signoff.check("validation", [outside], repo_dir=path, check_shas=True)[1], 4)

    def test_sha_prefixes_of_four_to_six_characters_and_short_prefixes(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "checkout"
            path.mkdir()
            self.repo(path)
            head = self.git(path, "rev-parse", "HEAD")
            verdict = Path(root) / "verdict"
            for length in (1, 2, 3, 4, 6):
                with self.subTest(length=length):
                    verdict.write_text("TANDEM-SHA: native=" + head[:length] + "\nVALIDATION: PASS\n")
                    document, code = tandem_signoff.check("validation", [verdict], repo_dir=path, check_shas=True)
                    self.assertEqual((code, document["status"]), (4, "stale") if length < 4 else (0, "pass"))

    def test_all_sha_declarations_are_checked_including_conflicts(self):
        with TemporaryDirectory() as root:
            path = Path(root) / "checkout"
            path.mkdir()
            self.repo(path)
            head = self.git(path, "rev-parse", "HEAD")
            wrong = "0" * 6 if head[0] != "0" else "1" * 6
            verdict = Path(root) / "verdict"
            for declarations in (
                ["TANDEM-SHA: native=" + wrong, "TANDEM-SHA: native=" + head],
                ["TANDEM-SHA: native=" + head, "TANDEM-SHAS: native=" + wrong],
                ["TANDEM-SHAS: native=" + wrong + " native=" + head],
            ):
                with self.subTest(declarations=declarations):
                    verdict.write_text("\n".join(declarations + ["VALIDATION: PASS"]))
                    document, code = tandem_signoff.check("validation", [verdict], repo_dir=path, check_shas=True)
                    self.assertEqual((code, document["status"]), (4, "stale"))
            verdict.write_text("TANDEM-SHA: native=" + head[:6] + "\nTANDEM-SHAS: native=" + head[:8] +
                               "\nVALIDATION: PASS")
            self.assertEqual(tandem_signoff.check("validation", [verdict], repo_dir=path, check_shas=True)[1], 0)


if __name__ == "__main__":
    unittest.main()
