#!/usr/bin/env python3
"""Public local CI command map for native-home; list without running or execute a tier."""

from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

ROOT = Path(__file__).resolve().parent.parent
SCHEMA = "tandem-ci/v1"
TIERS = ("linux", "macos", "all")


def commands(tier: str, base: str = "origin/main") -> List[Dict[str, object]]:
    """Return ordered, public CI commands (workflow setup/upload steps are intentionally omitted)."""
    if tier not in TIERS:
        raise ValueError("unknown tier: %s" % tier)
    selected = []
    linux = [
        ("mockups", ["python3", "tools/mockups_check.py"]),
        ("mockups-index", ["python3", "tools/mockups_index.py", "--check"]),
        ("storybook-catalog", ["python3", "tools/storybook_catalog.py", "--check"]),
        ("pattern-guard", ["python3", "tools/pattern_guard.py"]),
        ("components-index", ["python3", "tools/components_index.py", "--check"]),
        ("house-scan", ["python3", "tools/house_scan.py", "--base", base]),
        ("build-path-check", ["python3", "tools/build_path_check.py", "--base", base]),
        ("motion-lint", ["tools/lint_motion.sh"]),
        ("test-plans", ["python3", "tools/test_plans.py", "--check"]),
        ("test-suites", ["python3", "tools/test_suites.py", "check"]),
        ("swift-package", ["swift", "package", "--package-path", "apple", "dump-package"]),
        ("tool-tests-release", ["tools/run_tool_tests.sh", "release"]),
        ("tool-tests-core", ["tools/run_tool_tests.sh", "core"]),
    ]
    macos = [
        ("macos-build", ["tools/ios_uitest.sh", "--only", "iphone", "--plan", "Smoke", "--force", "--build-only"]),
        ("smoke-iphone", ["tools/ios_uitest.sh", "--only", "iphone", "--plan", "Smoke", "--force"]),
        ("smoke-duo", ["tools/ios_uitest.sh", "--only", "duo", "--plan", "Smoke", "--force"]),
        ("smoke-ipad", ["tools/ios_uitest.sh", "--only", "ipad", "--plan", "Smoke", "--force"]),
        ("journeys-iphone", ["tools/ios_uitest.sh", "--only", "iphone", "--changed", "--force", "--no-hosted"]),
        ("journeys-duo", ["tools/ios_uitest.sh", "--only", "duo", "--changed", "--force", "--no-hosted"]),
        ("journeys-ipad", ["tools/ios_uitest.sh", "--only", "ipad", "--changed", "--force", "--no-hosted"]),
        ("hosted-iphone", ["tools/ios_uitest.sh", "--only", "iphone", "--hosted", "--force"]),
        ("hosted-duo", ["tools/ios_uitest.sh", "--only", "duo", "--hosted", "--force"]),
        ("swift-test", ["python3", "tools/devcap.py", "run", "--pool", "build", "--pool", "swift-test",
                        "--hold", "3600", "--purpose", "local CI swift test", "--",
                        "swift", "test", "--package-path", "apple"]),
        ("coverage-changed", ["tools/apple_coverage.sh", "--changed"]),
        ("release-build", ["python3", "tools/devcap.py", "run", "--pool", "build", "--hold", "3600",
                           "--purpose", "local CI release build", "--", "bash", "-c",
                           "set -euo pipefail; cd apple; xcodegen generate --quiet; "
                           'xcodebuild build -project FentonHome.xcodeproj -scheme FentonHome -configuration Release '
                           '-destination generic/platform=iOS -derivedDataPath "${DERIVED:?}" CODE_SIGNING_ALLOWED=NO']),
    ]
    for name, items in (("linux", linux), ("macos", macos)):
        if tier not in (name, "all"):
            continue
        for identifier, argv in items:
            selected.append({"id": identifier, "tier": name, "cwd": str(ROOT), "cmd": argv,
                             "shell": shlex.join(argv)})
    return selected


def execute(items: Sequence[Dict[str, object]], base: str) -> int:
    """Execute each command in order and preserve the first failure."""
    env = os.environ.copy()
    env["FENTON_AFFECTED_BASE"] = base
    env.setdefault("DERIVED", str(ROOT / "apple" / ".build" / "ci-local-release"))
    for item in items:
        argv = item["cmd"]
        print("+ %s" % item["shell"], file=sys.stderr, flush=True)
        try:
            result = subprocess.run(argv, cwd=item["cwd"], env=env, check=False)
        except OSError as error:
            print("ci_local: %s: %s" % (item["id"], error), file=sys.stderr)
            return 1
        if result.returncode:
            return result.returncode if result.returncode > 0 else 128 - result.returncode
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    """List or execute the selected tier."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tier", choices=TIERS, default="linux")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--base", default="origin/main")
    args = parser.parse_args(argv)
    items = commands(args.tier, args.base)
    document = {"schema": SCHEMA, "repo": "native", "tier": args.tier, "commands": items}
    if args.list:
        if args.json:
            print(json.dumps(document, sort_keys=True))
        else:
            for item in items:
                print("%s: %s" % (item["id"], item["shell"]))
        return 0
    if args.json:
        print("ci_local: --json requires --list", file=sys.stderr)
        return 2
    return execute(items, args.base)


if __name__ == "__main__":
    sys.exit(main())
