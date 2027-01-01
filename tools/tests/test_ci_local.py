"""Public local CI map and drift against pr-checks.yml."""

import json
import re
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_local  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github" / "workflows" / "pr-checks.yml"
CI_ONLY_JOBS = {"scope", "denylist-scan", "pr-checks", "report-red-main", "close-red-main"}
HOSTED_ONLY_WRAPPERS = {"tools/ci_macos.sh"}
CI_ONLY_STEPS = {
    "Summary", "Keep the logs", "Derived data and products paths", "Prepare the runner",
    "Selected Xcode (cache key)", "Restore DerivedData", "Pack the test products", "Upload the test products",
    "Timing summary", "Save DerivedData (main only)", "Require the immutable test-products artifact",
    "Download the test products", "Unpack the test products", "Reuse the built products",
    "Restore SwiftPM caches", "Simulator diagnostics", "Keep the ${{ matrix.family }} results",
    "Save SwiftPM caches (main only)", "Derived data path", "Changed-file coverage (95% logic)",
    "Keep the coverage logs", "Derived data path (runner context is not allowed in job env)",
}
STEPS = {
    "Mockups": {"mockups", "mockups-index", "storybook-catalog"},
    "Pattern and component registry": {"pattern-guard", "components-index"},
    "House-data lint": {"house-scan"}, "No build/ paths added": {"build-path-check"},
    "Motion lint": {"motion-lint"}, "Test plans are current": {"test-plans"},
    "Test suites resolve": {"test-suites"}, "Tool tests - release": {"tool-tests-release"},
    "Swift package manifest (Linux)": {"swift-package"},
    "Tool tests - core": {"tool-tests-core"}, "Build the test products": {"macos-build"},
    "Smoke on ${{ matrix.family }}": {"smoke-iphone", "smoke-duo", "smoke-ipad"},
    "Journeys the diff reaches on ${{ matrix.family }}": {"journeys-iphone", "journeys-duo", "journeys-ipad"},
    "Hosted tests the diff reaches on iphone": {"hosted-iphone"},
    "Hosted fold tests the diff reaches on duo": {"hosted-duo"}, "swift test": {"swift-test"},
    "Changed-file coverage (95% logic)": {"coverage-changed"},
    "Release build (generic iOS, unsigned)": {"release-build"},
}


class LocalCiTests(unittest.TestCase):
    def test_list_json_contract_and_tier_selection(self):
        out = subprocess.run([sys.executable, str(ROOT / "tools" / "ci_local.py"), "--tier", "linux",
                              "--list", "--json"], cwd=ROOT, capture_output=True, text=True, check=True)
        self.assertEqual(out.stderr, "")
        document = json.loads(out.stdout)
        self.assertEqual(document["schema"], "tandem-ci/v1")
        self.assertEqual((document["repo"], document["tier"]), ("native", "linux"))
        self.assertEqual({item["tier"] for item in document["commands"]}, {"linux"})
        for item in document["commands"]:
            self.assertEqual(set(item), {"id", "tier", "cwd", "cmd", "shell"})
            self.assertEqual(item["cwd"], str(ROOT))
            self.assertTrue(item["cmd"])
        self.assertEqual({item["id"] for item in ci_local.commands("all")},
                         {item["id"] for item in ci_local.commands("linux") + ci_local.commands("macos")})
        self.assertIn("custom-base", next(item for item in ci_local.commands("linux", "custom-base")
                                          if item["id"] == "build-path-check")["cmd"])
        self.assertEqual(next(item for item in ci_local.commands("linux", "custom-base")
                              if item["id"] == "house-scan")["cmd"],
                         ["python3", "tools/house_scan.py", "--base", "custom-base"])

    def test_execution_stops_at_first_failure_and_sets_base(self):
        commands = ci_local.commands("linux")[:3]
        with mock.patch.object(ci_local.subprocess, "run", side_effect=[
            subprocess.CompletedProcess([], 0), subprocess.CompletedProcess([], 7),
        ]) as run, mock.patch("sys.stderr"):
            self.assertEqual(ci_local.execute(commands, "origin/topic"), 7)
        self.assertEqual(run.call_count, 2)
        self.assertEqual(run.call_args.kwargs["env"]["FENTON_AFFECTED_BASE"], "origin/topic")

    def test_linux_swift_package_check(self):
        linux = {item["id"]: item for item in ci_local.commands("linux")}
        self.assertEqual(linux["swift-package"]["cmd"], ["swift", "package", "--package-path", "apple", "dump-package"])
        self.assertIn("tool-tests-core", linux)
        self.assertIn("house-scan", linux)
        self.assertIn('tools/house_scan.py --base "origin/$BASE_REF"', WORKFLOW.read_text())
        self.assertIn('github.event_name', WORKFLOW.read_text().split("House-data lint", 1)[1].split("No build/ paths added", 1)[0])

    def test_local_macos_never_invokes_hosted_ci_wrapper(self):
        macos = {item["id"]: item for item in ci_local.commands("macos")}
        self.assertTrue(all(not set(item["cmd"]).intersection(HOSTED_ONLY_WRAPPERS) for item in macos.values()))
        self.assertEqual(macos["macos-build"]["cmd"], ["tools/ios_uitest.sh", "--only", "iphone", "--plan", "Smoke",
                                                        "--force", "--build-only"])
        for family in ("iphone", "duo", "ipad"):
            self.assertEqual(macos["smoke-" + family]["cmd"],
                             ["tools/ios_uitest.sh", "--only", family, "--plan", "Smoke", "--force"])
            self.assertEqual(macos["journeys-" + family]["cmd"],
                             ["tools/ios_uitest.sh", "--only", family, "--changed", "--force", "--no-hosted"])
        for family in ("iphone", "duo"):
            self.assertEqual(macos["hosted-" + family]["cmd"],
                             ["tools/ios_uitest.sh", "--only", family, "--hosted", "--force"])
        self.assertEqual(macos["swift-test"]["cmd"],
                         ["python3", "tools/devcap.py", "run", "--pool", "build", "--pool", "swift-test",
                          "--hold", "3600", "--purpose", "local CI swift test", "--",
                          "swift", "test", "--package-path", "apple"])
        release = macos["release-build"]["cmd"]
        self.assertEqual(release[:11], ["python3", "tools/devcap.py", "run", "--pool", "build",
                                        "--hold", "3600", "--purpose", "local CI release build", "--", "bash"])
        self.assertEqual(release[11], "-c")
        self.assertIn("xcodebuild build -project FentonHome.xcodeproj", release[12])
        runner = (ROOT / "tools" / "ios_uitest.sh").read_text()
        self.assertIn('DEVCAP=(python3 "$ROOT/tools/devcap.py" run', runner)
        self.assertIn('DEVCAP=(python3 "$ROOT/tools/ci_hosted.py" devcap run', runner)

    def test_workflow_drift(self):
        text = WORKFLOW.read_text()
        job = None
        steps = {}
        for line in text.split("jobs:\n", 1)[1].splitlines():
            match = re.match(r"^  ([a-z][a-z-]+):$", line)
            if match:
                job = match.group(1)
                if job not in CI_ONLY_JOBS:
                    steps[job] = set()
            match = re.match(r"^      - name: (.+)$", line)
            if match and job not in CI_ONLY_JOBS:
                steps[job].add(match.group(1))
        self.assertEqual(set(steps), {"linux-checks", "tool-tests-core", "macos-build", "macos-test",
                                      "coverage-changed", "build-release"})
        for name, step_names in steps.items():
            for step in step_names:
                if step not in CI_ONLY_STEPS or step in STEPS:
                    self.assertIn(step, STEPS, (name, step))
                    for identifier in STEPS[step]:
                        self.assertIn(identifier, {item["id"] for item in ci_local.commands("all")})
        for item in ci_local.commands("all"):
            identifier = item["id"]
            self.assertIn(identifier, set().union(*STEPS.values()))
            if identifier == "release-build":
                self.assertIn("xcodebuild build -project FentonHome.xcodeproj", text)
                self.assertIn("xcodegen generate --quiet", text)
            elif identifier.startswith("tool-tests-"):
                self.assertIn("tools/run_tool_tests.sh", text)
            elif identifier == "swift-package":
                self.assertIn("swift package --package-path apple dump-package", text)
            elif identifier in {"mockups", "mockups-index", "storybook-catalog", "pattern-guard", "components-index",
                                "house-scan", "build-path-check", "motion-lint", "test-plans", "test-suites",
                                "coverage-changed"}:
                self.assertIn(item["cmd"][1] if item["cmd"][0] == "python3" else item["cmd"][0], text)
            elif identifier == "swift-test":
                self.assertIn("tools/ci_macos.sh swift-test", text)
            elif identifier == "macos-build":
                self.assertIn("tools/ci_macos.sh build", text)
            elif identifier.startswith(("smoke-", "journeys-", "hosted-")):
                mode, family = identifier.split("-", 1)
                self.assertIn("tools/ci_macos.sh " + mode + " " +
                              ("${{ matrix.family }}" if mode in {"smoke", "journeys"} else family), text)
            else:
                self.fail("unmapped workflow command: " + identifier)


if __name__ == "__main__":
    unittest.main()
