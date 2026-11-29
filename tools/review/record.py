#!/usr/bin/env python3
"""Record the pre-merge reviewer's verdict.

Usage: ``tools/review/record.py [FILE|-] [--pr N [--reviewed-head SHA]] [--lane BRANCH] [--root WORKTREE]``. Pinned mode accepts its verdict
only on stdin, as used by the canonical ``--pr N --reviewed-head SHA <<'VERDICT'`` heredoc. ``--root`` records for the checkout
at WORKTREE from any cwd (the branch and head are read there, the stamp must name that directory); with legacy ``--pr`` the PR's head branch
must equal that checkout's branch. ``--pr N --reviewed-head SHA`` instead binds an interactive review to an immutable, open
``SFenton/native-home`` PR from a clean, current checkout of ``main``. It writes both the worktree record and the trusted lane store without
checking out or executing PR code and without editing the PR body.

The verifier reads verdict JSON (stdin or FILE), validates it, stamps the branch and head SHA, and writes ``build/review/<branch>.json`` (read by
``tools/pr_land.sh`` and ``tools/ship.sh``). Legacy ``--pr`` still replaces the review summary section of the PR body.

``--post-check SHA --repo OWNER/NAME`` is the server-side backstop that ``tools/ship.sh`` runs after a push: it posts the check run ``ai-review``
for SHA as the reviewer App only when ``tools/review_verdict.py`` finds a pass for exactly that sha (the push gate's rule, so the check is never greener than the gate).
When it cannot post it prints ``ai-review check NOT posted: <reason>``
and exits 3.

Only the reviewer records: ``tools/hooks/review_guard.py`` lets a session whose ``agent_type`` is ``reviewer`` run this script and leaves an
identity stamp that is copied into the verdict as ``reviewer`` (``pr_land`` and ``lane_land`` refuse a verdict without it); no other session
may write ``build/review/*.json``.

The review round cap is enforced here: recording round 3 or later needs ``--confirm-round "reason"``. The rule is two
rounds; a blocker after round 2 goes to Needs Decision, and a confirmation pass after round 2 that finds no blockers
is allowed, with the reason on the record (stored as ``round_confirmation``).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import gh_app_token  # noqa: E402  (already in the protected import closure; never import a landing tool here)
import review_verdict  # noqa: E402  (the push gate's reader; protected the same way)


def review_file_name(branch: str) -> str:
    """``build/review/`` file name for a branch (``/`` becomes ``__``). Kept equal to ``pr_land.review_file_name`` by a test; this file
    imports nothing from the landing tools, so the recorder's import closure stays small enough to protect (owner-only set)."""
    return branch.replace("/", "__") + ".json"


#: Where ``tools/hooks/review_guard.py`` leaves the identity of the reviewer about to run this script (kept equal by a test).
IDENT_PATH = Path.home() / ".cache" / "fenton-hass" / "reviewer-ident.json"
IDENT_MAX_AGE = 900.0

VERDICTS = ("pass", "changes", "blocker")
SEVERITIES = ("blocker", "major", "minor")
START, END = "<!-- review:start -->", "<!-- review:end -->"
#: The check run GitHub's ruleset requires on the PR head, the App that posts it, and the cap on its text (the API limit is 65535).
CHECK_NAME = "ai-review"
CHECK_ROLE = "reviewer"
SUMMARY_MAX = 60000
PR_REPOSITORY = "SFenton/native-home"
PR_FIELDS = ("number", "state", "isCrossRepository", "baseRefName", "baseRefOid", "baseRepository", "headRefName", "headRefOid",
             "headRepository")
SCRIPT_ROOT = Path(__file__).resolve().parents[2]
FINDING_FIELDS = ("severity", "rule", "file", "detail", "fix")


class RecordRefused(ValueError):
    """A protected PR review cannot be bound safely."""


def validate(data: Dict[str, Any]) -> List[str]:
    """Problems with a verdict document; empty when valid."""
    problems = []
    if not isinstance(data, dict):
        return ["verdict document must be a JSON object"]
    if data.get("verdict") not in VERDICTS:
        problems.append("verdict must be pass, changes or blocker")
    findings = data.get("findings") or []
    if not isinstance(findings, list):
        return problems + ["findings must be an array"]
    for i, f in enumerate(findings):
        if not isinstance(f, dict):
            problems.append(f"finding {i}: finding must be an object")
            continue
        if f.get("severity") not in SEVERITIES:
            problems.append(f"finding {i}: severity must be blocker, major or minor")
        for key in ("rule", "detail"):
            if not f.get(key):
                problems.append(f"finding {i}: {key} is required")
    if not problems and data["verdict"] != derive_verdict(findings):
        problems.append(f"verdict {data['verdict']} does not match the findings (expected "
                        f"{derive_verdict(findings)}: pass = only minors, changes = a major and no "
                        "blocker, blocker = any blocker)")
    return problems


def derive_verdict(findings: List[Dict[str, Any]]) -> str:
    """The verdict the severities imply."""
    severities = {f.get("severity") for f in findings}
    return "blocker" if "blocker" in severities else "changes" if "major" in severities else "pass"


def check_outcome(data: Dict[str, Any]) -> tuple:
    """``(conclusion, title)`` of the ``ai-review`` check for a recorded verdict. ``success`` when the verdict is ``pass``, or ``changes``
    at the round cap (``round >= MAX_ROUNDS``) with no blocker finding; ``failure`` otherwise (round 1 ``changes``, any blocker)."""
    verdict, rnd = data.get("verdict"), int(data.get("round") or 1)
    blocker = any(f.get("severity") == "blocker" for f in data.get("findings") or [])
    ok = verdict == "pass" or (verdict == "changes" and rnd >= MAX_ROUNDS and not blocker)
    return ("success" if ok else "failure"), f"{CHECK_NAME}: {verdict} (round {rnd})"


def check_payload(data: Dict[str, Any]) -> Dict[str, Any]:
    """The ``POST /repos/{repo}/check-runs`` body for a recorded verdict, bound to the reviewed head (``data["head"]``)."""
    conclusion, title = check_outcome(data)
    lines = []
    for f in data.get("findings") or []:
        lines.append(f"{f['severity']} [{f['rule']}] {f.get('file') or '-'}: {f['detail']}" + (f" Fix: {f['fix']}" if f.get("fix") else ""))
    return {"name": CHECK_NAME, "head_sha": data["head"], "status": "completed", "conclusion": conclusion,
            "completed_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "output": {"title": title, "summary": summary(data)[:SUMMARY_MAX], "text": "\n".join(lines)[:SUMMARY_MAX]}}


def post_check(repo: str, payload: Dict[str, Any]) -> Any:
    """Post the check run as the reviewer App (token narrowed to issues write, pull_requests read, checks write). Raises ``AppError``."""
    bearer = gh_app_token.token(CHECK_ROLE, extra={"checks": "write"})
    return gh_app_token.api_request("POST", f"repos/{repo}/check-runs", bearer, payload)


def lane_verdict(sha: str, directory: Optional[Path] = None) -> Optional[Dict[str, Any]]:
    """The newest record that passes ``sha`` by the push gate's own rule (``review_verdict.counts``: reviewer identity, ``pass``, exact full-sha
    ``head``, no major or blocker finding), or ``None``. The store is ``review_verdict``'s (the account's home), so the server check can never be
    greener than the local gate."""
    found = []
    for path in review_verdict.verdict_files(sha, directory):
        if review_verdict.counts(path, sha):
            try:
                found.append((path.stat().st_mtime, json.loads(path.read_text())))
            except (OSError, ValueError):
                continue
    return max(found, key=lambda item: item[0])[1] if found else None


def post_check_for(sha: str, repo: str, directory: Optional[Path] = None) -> int:
    """Post the ``ai-review`` check for ``sha``, only when ``review_verdict.has_pass`` says so: 0 when posted, 3 (after an
    ``ai-review check NOT posted: <reason>`` line) when not, including a malformed record. Never prints a token."""
    try:
        verdict = lane_verdict(sha, directory)
        if verdict is None:
            raise gh_app_token.AppError(f"no independent pass for {sha[:12]}")
        post_check(repo, check_payload(verdict))
    except (gh_app_token.AppError, KeyError, TypeError, ValueError, AttributeError) as exc:
        reason = str(exc) if isinstance(exc, gh_app_token.AppError) else f"unusable verdict record ({type(exc).__name__})"
        print(f"ai-review check NOT posted: {reason}; GitHub will keep the PR blocked once the check is required", file=sys.stderr)
        return 3
    print(f"posted {CHECK_NAME} {check_outcome(verdict)[0]} on {sha[:8]}")
    return 0


def next_round(previous: Dict[str, Any], head: str) -> int:
    """Round 1 first; bumped only when the head moved after a ``changes`` verdict. ``round`` in the input is ignored."""
    if not previous:
        return 1
    rnd = int(previous.get("round") or 1)
    if previous.get("head") != head and previous.get("verdict") == "changes":
        return rnd + 1
    return rnd


MAX_ROUNDS = 2


def round_refusal(round_number: int, reason: Optional[str], verdict: str = "pass") -> Optional[str]:
    """Why recording ``round_number`` is refused, or ``None``. Round 3+ needs ``--confirm-round``, and a ``blocker``
    verdict at round 3+ is refused even with one."""
    if round_number > MAX_ROUNDS and verdict == "blocker":
        return (f"round {round_number} has a blocker; a blocker after round {MAX_ROUNDS} parks as Needs Decision, "
                "it is not recorded as another round, even with --confirm-round.")
    if round_number <= MAX_ROUNDS or (reason or "").strip():
        return None
    return (f"round {round_number} exceeds the {MAX_ROUNDS}-round rule (a blocker after round {MAX_ROUNDS} goes to "
            "Needs Decision, not another round). A confirmation pass with no blockers is allowed: "
            'pass --confirm-round "reason".')


def summary(data: Dict[str, Any]) -> str:
    """Markdown for the PR body."""
    lines = [START, f"### Review: {data['verdict']} (round {data['round']})"]
    for f in data.get("findings") or []:
        where = f" `{f['file']}`" if f.get("file") else ""
        fix = f" Fix: {f['fix']}" if f.get("fix") else ""
        lines.append(f"- **{f['severity']}** [{f['rule']}]{where}: {f['detail']}{fix}")
    if not data.get("findings"):
        lines.append("No findings.")
    lines.append(END)
    return "\n".join(lines)


def merge_body(body: str, section: str) -> str:
    """``body`` with the review section replaced, or appended when there is none."""
    pattern = re.compile(re.escape(START) + ".*?" + re.escape(END), re.S)
    return pattern.sub(lambda _m: section, body) if pattern.search(body) else (body.rstrip() + "\n\n" + section + "\n")


def reviewer_identity(path: Path = IDENT_PATH, now: Optional[float] = None, cwd: Optional[str] = None,
                      exact_cwd: bool = False) -> Optional[Dict[str, str]]:
    """Who is recording: the stamp ``review_guard`` leaves when the session whose ``agent_type`` is ``reviewer`` runs this script, or ``None``
    (no stamp, a stale one, one for another directory, or one of another agent type). Optional provider and pinned-command seal metadata
    comes only from that stamp. Verdicts without it are refused by the landers."""
    import os
    import time
    try:
        stamp = json.loads(path.read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(stamp, dict) or stamp.get("agent_type") != "reviewer" or not str(stamp.get("session_id") or ""):
        return None
    if (time.time() if now is None else now) - float(stamp.get("at") or 0) > IDENT_MAX_AGE:
        return None
    where = os.path.realpath(cwd or os.getcwd())
    stamped_cwd = os.path.realpath(str(stamp.get("cwd") or "")) if stamp.get("cwd") else ""
    if exact_cwd and stamped_cwd != where:
        return None
    if not exact_cwd and stamped_cwd and stamped_cwd != where and not where.startswith(stamped_cwd + os.sep):
        return None
    stamped_agent_id = stamp.get("agent_id")
    identity = {"agent_type": "reviewer", "session_id": str(stamp["session_id"]),
                "agent_id": stamped_agent_id if isinstance(stamped_agent_id, str) else ""}
    for key in ("provider", "pr", "reviewed_head", "verdict_sha256"):
        if isinstance(stamp.get(key), str):
            identity[key] = stamp[key]
    return identity


def git(*args: str) -> str:
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout.strip()


def repository_slug(repository: Any) -> str:
    """The ``nameWithOwner`` of a ``gh --json`` repository object."""
    if not isinstance(repository, dict):
        return ""
    name_with_owner = repository.get("nameWithOwner")
    if isinstance(name_with_owner, str) and name_with_owner.strip():
        return name_with_owner
    owner = repository.get("owner")
    login = owner.get("login") if isinstance(owner, dict) else ""
    name = repository.get("name")
    return f"{login}/{name}" if login and isinstance(name, str) else ""


def authoritative_pr(number: str) -> Dict[str, Any]:
    """Read one PR from the pinned repository, refusing a failed or non-object response."""
    try:
        process = subprocess.run(["gh", "pr", "view", number, "--repo", PR_REPOSITORY, "--json", ",".join(PR_FIELDS)],
                                 capture_output=True, text=True, check=True)
        data = json.loads(process.stdout)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RecordRefused(f"cannot read authoritative {PR_REPOSITORY} PR {number}") from exc
    except ValueError as exc:
        raise RecordRefused(f"GitHub returned invalid PR metadata for {PR_REPOSITORY} PR {number}") from exc
    if not isinstance(data, dict):
        raise RecordRefused("GitHub returned invalid PR metadata (expected an object)")
    return data


def bind_pr(number: str, reviewed_head: str) -> tuple:
    """Return ``(branch, head, base)`` for an authoritative, open same-repo main PR at ``reviewed_head``."""
    if not number.isdigit() or int(number) < 1:
        raise RecordRefused("--pr must be a positive pull request number")
    if not re.fullmatch(r"[0-9a-f]{40}", reviewed_head):
        raise RecordRefused("--reviewed-head must be a full lowercase 40-character SHA")
    metadata = authoritative_pr(number)
    if metadata.get("number") != int(number):
        raise RecordRefused(f"GitHub returned metadata for a different PR than {number}")
    if metadata.get("state") != "OPEN":
        raise RecordRefused(f"PR {number} is not open")
    if metadata.get("isCrossRepository") is not False:
        raise RecordRefused(f"PR {number} must not come from a fork")
    if repository_slug(metadata.get("baseRepository")).lower() != PR_REPOSITORY.lower():
        raise RecordRefused(f"PR {number} is not based in {PR_REPOSITORY}")
    if repository_slug(metadata.get("headRepository")).lower() != PR_REPOSITORY.lower():
        raise RecordRefused(f"PR {number} head is not in {PR_REPOSITORY}")
    if metadata.get("baseRefName") != "main":
        raise RecordRefused(f"PR {number} base is not main")
    branch = metadata.get("headRefName")
    head = metadata.get("headRefOid")
    base = metadata.get("baseRefOid")
    if not isinstance(branch, str) or not branch:
        raise RecordRefused(f"PR {number} has no head branch")
    if "__" in branch:
        raise RecordRefused(f"PR {number} head branch is ambiguous in the trusted review store")
    try:
        git("check-ref-format", "--branch", branch)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RecordRefused(f"PR {number} head branch is not a safe Git branch name") from exc
    if not isinstance(head, str) or not re.fullmatch(r"[0-9a-f]{40}", head):
        raise RecordRefused(f"PR {number} has no full head commit")
    if not isinstance(base, str) or not re.fullmatch(r"[0-9a-f]{40}", base):
        raise RecordRefused(f"PR {number} has no full base commit")
    if head != reviewed_head:
        raise RecordRefused(f"PR {number} moved: GitHub has {head}, not reviewed head {reviewed_head}")
    return branch, head, base


def trusted_base_checkout(base_head: str, reviewed_head: str) -> Path:
    """The clean, current native-home main checkout containing the immutable reviewed commit."""
    try:
        root = Path(git("rev-parse", "--show-toplevel")).resolve()
        branch = git("rev-parse", "--abbrev-ref", "HEAD")
        local_head = git("rev-parse", "HEAD")
        origin_main = git("rev-parse", "--verify", "refs/remotes/origin/main^{commit}")
        origin = git("remote", "get-url", "origin")
        dirty = git("status", "--porcelain", "--untracked-files=all")
        local_reviewed = git("rev-parse", "--verify", f"{reviewed_head}^{{commit}}")
    except (OSError, subprocess.CalledProcessError, ValueError) as exc:
        raise RecordRefused("cannot verify the trusted base checkout and reviewed commit") from exc
    if root != SCRIPT_ROOT:
        raise RecordRefused("this recorder is not running from the trusted main checkout")
    if review_verdict.remote_kind(origin) != "native-home":
        raise RecordRefused("trusted base checkout origin is not SFenton/native-home")
    if branch != "main":
        raise RecordRefused(f"trusted base checkout must be on main, not {branch}")
    if dirty:
        raise RecordRefused("trusted base checkout is not clean")
    if local_head != base_head or origin_main != base_head:
        raise RecordRefused("trusted base checkout is stale or differs from GitHub's main")
    if local_reviewed != reviewed_head:
        raise RecordRefused("the reviewed commit is not available as an immutable local commit")
    return root


def canonical_pr_verdict(data: Any, reviewed_head: str) -> Dict[str, Any]:
    """Only the reviewer-written verdict, findings and exact commit name survive protected-mode input."""
    if not isinstance(data, dict):
        raise RecordRefused("verdict document must be a JSON object")
    if data.get("head") != reviewed_head:
        raise RecordRefused(f"verdict head must name the reviewed commit {reviewed_head}")
    raw_findings = data.get("findings")
    if raw_findings is None:
        raw_findings = []
    findings = ([{key: finding[key] for key in FINDING_FIELDS if key in finding} if isinstance(finding, dict) else finding
                 for finding in raw_findings] if isinstance(raw_findings, list) else raw_findings)
    return {"verdict": data.get("verdict"), "head": reviewed_head, "findings": findings}


def record_pr(data: Any, stdin_text: str, args: argparse.Namespace) -> int:
    """Record a SHA-pinned interactive PR review from trusted main without reading PR code into the trusted process."""
    incompatible = []
    if args.lane:
        incompatible.append("--lane")
    if args.root:
        incompatible.append("--root")
    if args.repo:
        incompatible.append("--repo")
    if args.post_check:
        incompatible.append("--post-check")
    if incompatible:
        print(f"record: --pr --reviewed-head cannot be combined with {', '.join(incompatible)}", file=sys.stderr)
        return 2
    identity = reviewer_identity(cwd=str(SCRIPT_ROOT.resolve()), exact_cwd=True)
    if identity is None:
        print("record: no exact trusted-checkout reviewer identity: only the reviewer (agent_type reviewer, through the "
              "review_guard hook) records a verdict",
              file=sys.stderr)
        return 2
    if (identity.get("provider") != "github-copilot" or not isinstance(identity.get("agent_id"), str)
            or not identity["agent_id"].strip()):
        print("record: pinned PR review requires the stamped GitHub Copilot child reviewer identity with a nonempty agent_id",
              file=sys.stderr)
        return 2
    expected_digest = hashlib.sha256(stdin_text.strip().encode()).hexdigest()
    sealed = (("pr", args.pr), ("reviewed_head", args.reviewed_head), ("verdict_sha256", expected_digest))
    if any(identity.get(key) != expected for key, expected in sealed):
        print("record: pinned PR review identity stamp does not seal this --pr, --reviewed-head and stdin verdict",
              file=sys.stderr)
        return 2
    try:
        branch, head, base = bind_pr(args.pr, args.reviewed_head)
        root = trusted_base_checkout(base, head)
        canonical = canonical_pr_verdict(data, args.reviewed_head)
        problems = validate(canonical)
        if problems:
            raise RecordRefused("; ".join(problems))
    except RecordRefused as exc:
        print(f"record: {exc}", file=sys.stderr)
        return 2
    out = root / "build" / "review" / review_file_name(branch)
    previous: Dict[str, Any] = {}
    if out.is_file():
        try:
            previous = json.loads(out.read_text())
        except (OSError, ValueError):
            pass
    canonical["branch"], canonical["head"] = branch, head
    canonical["round"] = next_round(previous, head)
    refusal = round_refusal(canonical["round"], args.confirm_round, canonical["verdict"])
    if refusal:
        print(f"record: {refusal}", file=sys.stderr)
        return 2
    canonical["reviewer"] = identity
    if canonical["round"] > MAX_ROUNDS:
        canonical["round_confirmation"] = args.confirm_round.strip()
    lane_out = review_verdict.reviews_dir() / f"{branch.replace('/', '__')}-{head[:12]}.json"
    out.parent.mkdir(parents=True, exist_ok=True)
    lane_out.parent.mkdir(parents=True, exist_ok=True)
    rendered = json.dumps(canonical, indent=2) + "\n"
    out.write_text(rendered)
    lane_out.write_text(rendered)
    print(f"recorded {canonical['verdict']} (round {canonical['round']}) for {PR_REPOSITORY} PR {args.pr} at {head} -> {out}")
    return 0


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("file", nargs="?", default="-")
    parser.add_argument("--pr")
    parser.add_argument("--reviewed-head", metavar="SHA", help="immutable PR head for interactive review from trusted native-home main")
    parser.add_argument("--lane", metavar="BRANCH", help="also write the verdict where the interactive lane lander reads it "
                                                        "(~/hass-agents/reviews/<lane>-<head12>.json); HEAD must be the lane tip")
    parser.add_argument("--root", metavar="DIR", help="the PR's worktree (default: the current directory's checkout)")
    parser.add_argument("--post-check", metavar="SHA", help="post the ai-review check run for SHA from its recorded lane verdict (needs --repo); records nothing")
    parser.add_argument("--repo", metavar="OWNER/NAME", help="the repository for --post-check")
    parser.add_argument("--confirm-round", metavar="REASON", help="required to record round 3 or later")
    args = parser.parse_args(argv)
    if args.post_check:
        if args.reviewed_head:
            print("record: --reviewed-head is incompatible with --post-check", file=sys.stderr)
            return 2
        return post_check_for(args.post_check, args.repo) if args.repo else 2
    if args.reviewed_head and not args.pr:
        print("record: --reviewed-head requires --pr", file=sys.stderr)
        return 2
    if args.reviewed_head and args.file != "-":
        print("record: pinned --reviewed-head reviews accept the verdict only on stdin (FILE is -)", file=sys.stderr)
        return 2
    try:
        verdict_text = sys.stdin.read() if args.file == "-" else Path(args.file).read_text()
        data = json.loads(verdict_text)
    except ValueError as exc:
        print(f"record: not JSON: {exc}", file=sys.stderr)
        return 2
    if args.pr and args.reviewed_head:
        return record_pr(data, verdict_text, args)
    problems = validate(data)
    if problems:
        print("record: " + "; ".join(problems), file=sys.stderr)
        return 2
    root = str(Path(args.root).expanduser().resolve()) if args.root else None
    at = ["-C", root] if root else []  # every git call below runs in the PR's worktree when --root is given
    if root and not Path(root).is_dir():
        print(f"record: --root {args.root} is not a directory", file=sys.stderr)
        return 2
    branch = git(*at, "rev-parse", "--abbrev-ref", "HEAD")
    if branch != "HEAD" and args.pr:  # a checkout on another branch (the coordinator's primary) cannot stamp this PR
        pr_branch = json.loads(subprocess.run(["gh", "pr", "view", args.pr, "--json", "headRefName"], capture_output=True,
                                              text=True, check=True).stdout)["headRefName"]
        if pr_branch != branch:
            print(f"record: PR {args.pr} is branch {pr_branch}, but this checkout is on {branch}; run from the PR's worktree or pass --root", file=sys.stderr)
            return 2
    if branch == "HEAD":  # detached: the PR names the branch
        if not args.pr:
            print("record: detached HEAD; pass --pr N so the branch can be read from the PR", file=sys.stderr)
            return 2
        branch = json.loads(subprocess.run(["gh", "pr", "view", args.pr, "--json", "headRefName"], capture_output=True,
                                           text=True, check=True).stdout)["headRefName"]
    out = Path(git(*at, "rev-parse", "--show-toplevel")) / "build" / "review" / review_file_name(branch)
    previous: Dict[str, Any] = {}
    if out.is_file():
        try:
            previous = json.loads(out.read_text())
        except ValueError:
            pass
    data["branch"], data["head"] = branch, git(*at, "rev-parse", "HEAD")
    data["round"] = next_round(previous, data["head"])
    refusal = round_refusal(data["round"], args.confirm_round, data["verdict"])
    if refusal:
        print(f"record: {refusal}", file=sys.stderr)
        return 2
    identity = (reviewer_identity(cwd=root) if root else reviewer_identity())
    if identity is None:
        print("record: no reviewer identity: only the reviewer (agent_type reviewer, through the review_guard hook) records a verdict", file=sys.stderr)
        return 2
    if identity.get("provider") == "github-copilot":
        print("record: a GitHub Copilot reviewer identity is valid only with --pr --reviewed-head; legacy recording remains separate",
              file=sys.stderr)
        return 2
    data["reviewer"] = identity
    if data["round"] > MAX_ROUNDS:
        data["round_confirmation"] = args.confirm_round.strip()
    data.setdefault("findings", [])
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(data, indent=2) + "\n")
    if args.lane:
        lane_out = Path.home() / "hass-agents" / "reviews" / f"{args.lane.replace('/', '__')}-{data['head'][:12]}.json"
        lane_out.parent.mkdir(parents=True, exist_ok=True)
        lane_out.write_text(json.dumps(data, indent=2) + "\n")
    if args.pr:
        body = json.loads(subprocess.run(["gh", "pr", "view", args.pr, "--json", "body"], capture_output=True,
                                         text=True, check=True).stdout)["body"]
        subprocess.run(["gh", "pr", "edit", args.pr, "--body", merge_body(body, summary(data))], check=True)
    print(f"recorded {data['verdict']} (round {data['round']}) -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
