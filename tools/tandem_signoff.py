#!/usr/bin/env python3
"""Deterministic tandem diagnosis, sign-off and validation gates."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

SCHEMA = "tandem-signoff/v1"
LEDGER_SCHEMA = "tandem-ledger/v1"
ROLE_SCHEMA = "tandem-role/v1"
MARKER = "tandem-managed.json"
KINDS = ("diagnosis", "signoff", "validation")
TERMINALS = {
    "diagnosis": {"ROOT-CAUSE: PROVEN": "PROVEN", "ROOT-CAUSE: REROUTE": "REROUTE",
                  "ROOT-CAUSE: UNPROVEN": "UNPROVEN"},
    "signoff": {"SIGN-OFF: APPROVED": "APPROVED", "SIGN-OFF: CHANGES_REQUESTED": "CHANGES_REQUESTED",
                "SIGN-OFF: CHANGES-REQUESTED": "CHANGES_REQUESTED"},
    "validation": {"VALIDATION: PASS": "PASS", "VALIDATION: GREEN": "PASS",
                   "VALIDATION: FAIL": "FAIL", "VALIDATION: RED": "FAIL"},
}


def _unwrap(line: str) -> str:
    value = line.strip()
    for wrapper in ("**", "__", "`"):
        while value.startswith(wrapper) and value.endswith(wrapper) and len(value) >= len(wrapper) * 2:
            value = value[len(wrapper):-len(wrapper)].strip()
    return value


def _read(path: Path) -> str:
    try:
        return path.expanduser().read_text(encoding="utf-8")
    except (OSError, UnicodeError):
        return ""


def last_nonempty_line(path: Path) -> Tuple[str, Optional[str]]:
    """Return the resolved path and last non-empty raw line."""
    displayed = str(path.expanduser().resolve())
    for line in reversed(_read(path).splitlines()):
        if line.strip():
            return displayed, line.strip(" \t\r\n")
    return displayed, None


def parse_verdict(kind: str, path: Path) -> Dict[str, str]:
    """Parse the final line, accepting balanced Markdown wrappers."""
    displayed, raw = last_nonempty_line(path)
    value = _unwrap(raw) if raw is not None else ""
    return {"file": displayed, "rawLine": raw or "", "verdict": TERMINALS[kind].get(value, "MISSING")}


def findings_from(path: Path) -> List[Dict[str, object]]:
    """Read blockers and advisory findings; their location is 1-based."""
    findings = []
    for index, line in enumerate(_read(path).splitlines(), 1):
        match = re.match(r"^(BLOCKER|NIT|OUT-OF-SCOPE):\s*(.+)$", _unwrap(line))
        if match:
            findings.append({"severity": match.group(1), "text": match.group(2).strip(),
                             "file": str(path.expanduser().resolve()), "line": index})
    return findings


def _git(path: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", str(path), *args], capture_output=True, text=True, check=False)


def managed_marker(repo_dir: Path) -> Tuple[bool, Optional[Dict[str, object]]]:
    """Read the private Git marker; existence still governs even when its data is invalid."""
    result = _git(repo_dir, "rev-parse", "--git-dir")
    if result.returncode:
        return False, None
    git_dir = Path(result.stdout.strip())
    if not git_dir.is_absolute():
        git_dir = repo_dir / git_dir
    path = git_dir / MARKER
    if not path.is_file():
        return False, None
    try:
        marker = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        print("tandem-signoff: invalid managed marker %s: %s" % (path, error), file=sys.stderr)
        return True, None
    if not isinstance(marker, dict):
        print("tandem-signoff: invalid managed marker %s: expected an object" % path, file=sys.stderr)
        return True, None
    return True, marker


def role(repo_dir: Optional[Path] = None, shell: bool = False) -> Tuple[Dict[str, object], int]:
    """Resolve the native role and optional shell recovery command."""
    target = Path(repo_dir or Path.cwd()).expanduser().resolve()
    if not (target / "Package.swift").is_file() and not (target / "apple" / "Package.swift").is_file():
        return {"schema": ROLE_SCHEMA, "role": "foreign-repo", "managed": False,
                "marker": None, "repoDir": str(target)}, 0
    managed, marker = managed_marker(target)
    child = managed or "TANDEM_RUN" in os.environ
    document = {"schema": ROLE_SCHEMA, "role": "child" if child else "orchestrator",
                "managed": managed, "marker": marker, "repoDir": str(target)}
    if shell and managed and marker and isinstance(marker.get("envShellPath"), str):
        env_path = Path(marker["envShellPath"])
        if env_path.is_file():
            escaped = str(env_path).replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")
            document["shell"] = 'source "%s"' % escaped
    return document, 0


def _shas(path: Path) -> Dict[str, List[str]]:
    shas: Dict[str, List[str]] = {}
    for line in _read(path).splitlines():
        match = re.match(r"^TANDEM-SHA(?:S)?:\s*(.+)$", _unwrap(line))
        if not match:
            continue
        for part in match.group(1).split():
            if "=" in part:
                key, value = part.split("=", 1)
                if key:
                    shas.setdefault(key, []).append(value)
            elif re.fullmatch(r"[A-Za-z0-9_-]+", part):
                shas.setdefault("native", []).append(part)
    return shas


def verify_shas(files: Sequence[Path], repo_dir: Path) -> List[str]:
    """Require the native SHA in every file and a clean, matching checkout."""
    failures = []
    for file in files:
        shas = _shas(file)
        if "native" not in shas:
            failures.append("%s: missing native SHA" % file)
            continue
        status = _git(repo_dir, "status", "--porcelain")
        head = _git(repo_dir, "rev-parse", "HEAD")
        if status.returncode or head.returncode:
            failures.append("native: cannot inspect checkout")
        elif status.stdout.strip():
            failures.append("native: dirty working tree")
        else:
            actual = head.stdout.strip().lower()
            for declared in shas["native"]:
                if not re.fullmatch(r"[0-9a-fA-F]{4,40}", declared) or not actual.startswith(declared.lower()):
                    failures.append("native: SHA mismatch (expected %s, HEAD %s)" % (declared, head.stdout.strip()))
            if len({value.lower() for value in shas["native"]}) > 1:
                values = sorted({value.lower() for value in shas["native"]})
                if any(not left.startswith(right) and not right.startswith(left)
                       for index, left in enumerate(values) for right in values[index + 1:]):
                    failures.append("native: conflicting SHA declarations")
    return failures


def _ledger(path: Path, entry: Dict[str, object]) -> None:
    if path.exists():
        try:
            ledger = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, UnicodeError, json.JSONDecodeError) as error:
            raise ValueError("invalid ledger %s: %s" % (path, error)) from error
        if not isinstance(ledger, dict) or not isinstance(ledger.get("rounds"), list) or not isinstance(ledger.get("findings"), list):
            raise ValueError("invalid ledger %s: expected rounds and findings arrays" % path)
    else:
        ledger = {"schema": LEDGER_SCHEMA, "rounds": [], "findings": []}
    ledger["rounds"].append(entry)
    ledger["findings"].extend(entry["findings"])
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(ledger, indent=2) + "\n", encoding="utf-8")


def check(kind: str, files: Sequence[Path], *, min_files: Optional[int] = None,
          phase: Optional[int] = None, round_number: Optional[int] = None, max_rounds: int = 3,
          ledger: Optional[Path] = None, check_shas: bool = False, repo_dir: Optional[Path] = None,
          allow_managed: bool = False) -> Tuple[Dict[str, object], int]:
    """Aggregate terminal verdicts, blockers, SHAs and optional round/ledger state."""
    minimum = min_files if min_files is not None else (2 if kind == "signoff" else 1)
    if kind not in KINDS or minimum < 1 or max_rounds < 1 or (round_number is not None and round_number < 1):
        raise ValueError("kind, minimum, round and max must be valid positive values")
    target = Path(repo_dir or Path.cwd()).expanduser().resolve()
    managed, _ = managed_marker(target)
    if managed and not allow_managed:
        document = {"schema": SCHEMA, "kind": kind, "status": "child_refused", "unanimous": False,
                    "verdicts": [], "findings": [], "exitCode": 5, "minFiles": minimum, "max": max_rounds}
        return document, 5
    verdicts = [parse_verdict(kind, path) for path in files]
    findings = [finding for path in files for finding in findings_from(path)]
    values = [item["verdict"] for item in verdicts]
    passing = {"diagnosis": "PROVEN", "signoff": "APPROVED", "validation": "PASS"}[kind]
    contradictions = [verdict["file"] for verdict in verdicts if verdict["verdict"] == passing
                      and any(finding["file"] == verdict["file"] and finding["severity"] == "BLOCKER"
                              for finding in findings)]
    if len(files) < minimum or "MISSING" in values:
        status, code = "missing", 2
    elif kind == "diagnosis":
        if "REROUTE" in values:
            status, code = "reroute", 3
        elif "UNPROVEN" in values:
            status, code = "unproven", 1
        else:
            status, code = "proven", 0
    elif kind == "signoff":
        if "CHANGES_REQUESTED" in values:
            status, code = "changes_requested", 1
        else:
            status, code = "approved", 0
    else:
        if "FAIL" in values:
            status, code = "fail", 1
        else:
            status, code = "pass", 0
    document: Dict[str, object] = {"schema": SCHEMA, "kind": kind, "status": status,
                                   "verdicts": verdicts, "findings": findings, "exitCode": code,
                                   "minFiles": minimum, "max": max_rounds}
    if kind == "validation" and status == "fail" and not any(item["severity"] == "BLOCKER" for item in findings):
        status, code = "missing", 2
        document["reason"] = "VALIDATION: FAIL requires at least one BLOCKER: line"
    if contradictions:
        status, code = "malformed", 2
        document["reason"] = "passing terminal contradicts BLOCKER: finding in %s" % ", ".join(contradictions)
    if check_shas:
        failures = verify_shas(files, target)
        if failures:
            document["reasons"] = failures
            if not contradictions:
                status, code = "stale", 4
    if not contradictions and round_number is not None and (round_number > max_rounds or
            (round_number >= max_rounds and status in {"fail", "changes_requested", "reroute", "unproven"})):
        status, code = "cap_reached", 3
        document["reason"] = "round %s reached cap %s; escalate to operator" % (round_number, max_rounds)
    document.update(status=status, exitCode=code, unanimous=code == 0)
    if phase is not None:
        document["phase"] = phase
    if round_number is not None:
        document["round"] = round_number
    if ledger is not None:
        path = Path(ledger).expanduser().resolve()
        entry = {"at": datetime.now(timezone.utc).isoformat().replace("+00:00", "Z"),
                 "phase": phase, "round": round_number, "max": max_rounds, "minFiles": minimum,
                 "kind": kind, "status": status, "exitCode": code, "verdicts": verdicts, "findings": findings}
        _ledger(path, entry)
        document["ledger"] = str(path)
    return document, code


class ArgumentParser(argparse.ArgumentParser):
    """Use exit 2 for usage errors."""

    def error(self, message: str) -> None:
        self.print_usage(sys.stderr)
        print("%s: error: %s" % (self.prog, message), file=sys.stderr)
        raise SystemExit(2)


def positive(value: str) -> int:
    """An argparse positive integer."""
    try:
        number = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("must be a positive integer") from error
    if number < 1:
        raise argparse.ArgumentTypeError("must be a positive integer")
    return number


def build_parser() -> argparse.ArgumentParser:
    """Build the public CLI."""
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    check_parser = sub.add_parser("check")
    check_parser.add_argument("--kind", choices=KINDS, required=True)
    check_parser.add_argument("--min", dest="min_files", type=positive)
    check_parser.add_argument("--phase", type=positive)
    check_parser.add_argument("--round", dest="round_number", type=positive)
    check_parser.add_argument("--max", dest="max_rounds", type=positive, default=3)
    check_parser.add_argument("--ledger", type=Path)
    check_parser.add_argument("--check-sha", "--check-shas", dest="check_shas", action="store_true")
    check_parser.add_argument("--repo-dir", type=Path)
    check_parser.add_argument("--allow-managed", action="store_true")
    check_parser.add_argument("--json", action="store_true")
    check_parser.add_argument("files", nargs="+", type=Path)
    role_parser = sub.add_parser("role")
    role_parser.add_argument("--repo-dir", type=Path)
    role_parser.add_argument("--shell", action="store_true")
    role_parser.add_argument("--json", action="store_true")
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    """Run the CLI."""
    args = build_parser().parse_args(argv)
    try:
        if args.command == "role":
            document, code = role(args.repo_dir, args.shell)
            if args.json:
                print(json.dumps(document, sort_keys=True))
            elif args.shell and document.get("shell"):
                print(document["shell"])
            else:
                print(document["role"])
            return code
        document, code = check(args.kind, args.files, min_files=args.min_files, phase=args.phase,
                               round_number=args.round_number, max_rounds=args.max_rounds,
                               ledger=args.ledger, check_shas=args.check_shas,
                               repo_dir=args.repo_dir, allow_managed=args.allow_managed)
    except (OSError, ValueError) as error:
        print("tandem-signoff: %s" % error, file=sys.stderr)
        return 2
    if args.json:
        print(json.dumps(document, sort_keys=True))
    else:
        print("%s: %s" % (args.kind, document["status"]), file=sys.stderr)
    return code


if __name__ == "__main__":
    sys.exit(main())
