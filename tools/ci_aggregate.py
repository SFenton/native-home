#!/usr/bin/env python3
"""The verdict of the `pr-checks` aggregate job (hosted CI, .agents/workflow/ci.md).

A job that was skipped passes only when it was allowed to skip: scope-gated jobs (`macos-build`, `macos-test`,
`coverage-changed` (pull requests only), `build-release`) whose scope output says there was nothing to run, hosted macOS jobs while the repo variable ``HOSTED_MACOS`` is not ``on``, and the denylist
scan on a fork pull request. A core job that should have run and was skipped fails the aggregate,
so a wrong ``if`` can never turn it green with nothing run. A gated job missing from the workflow's ``needs`` fails it too, so dropping
one cannot let the aggregate pass blind. The macOS test matrix (`macos-test`, one leg per device family) runs the Smoke steps: a failed
leg fails the job. A matrix job's result is the worst of its legs. Failed and cancelled jobs always fail.

    NEEDS='<toJSON(needs)>' HOSTED_MACOS=on|'' EVENT=pull_request|push|... python3 tools/ci_aggregate.py

The base-trusted policy can opt in after a pull request policy job has run:

    python3 tools/ci_aggregate.py --policy-aware --policy-result verdict.json \
        --expect-base-sha BASE_SHA --expect-head-sha HEAD_SHA

The legacy invocation above intentionally has exactly its old behavior.  In
policy mode a missing, skipped, failed, cancelled or malformed ``pr-policy``
result is red on every event except a push to the default branch. On a pull
request, the direct ``tier0-emit`` producer must also succeed independently.
A trusted ``pass`` or ``product_only`` no-op bound to the expected SHAs is then
green. For pull requests only, an exact ``hold (tier1_required)`` is reported
but does not block the aggregate. It is not a passing Tier 1 measurement.

Stdlib only (macOS system Python 3.9 and Linux).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Dict, List, Mapping, Optional, Sequence, Tuple

#: Jobs that must succeed.
CORE = ("scope", "linux-checks", "tool-tests-core")
#: job -> (scope job that decides it, output key, hosted macOS?). Skipping is allowed when that output is not 'true'.
GATED = {
    "build-release": ("scope", "release", True),
    "macos-build": ("scope", "app", True),
    "macos-test": ("scope", "app", True),
    "coverage-changed": ("scope", "app", True),
}
#: Gated jobs that run on a push to main only: a pull request or manual run may skip them.
PUSH_ONLY = ("build-release",)
#: Gated jobs that run on a pull request only: a push to main or a manual run may skip them.
PR_ONLY = ("coverage-changed",)
#: Jobs that only a fork pull request skips.
BOTH = ("denylist-scan",)
POLICY_JOB = "pr-policy"
TIER0_EMIT_JOB = "tier0-emit"
POLICY_OUTCOMES = {"pass", "fail", "hold", "noop"}
POLICY_REASONS = {
    "append_only",
    "base_checkout_dirty",
    "base_checkout_unreadable",
    "base_sha_mismatch",
    "base_sha_unreadable",
    "driver_not_base",
    "git_objects_unreadable",
    "head_checkout_dirty",
    "head_checkout_unreadable",
    "head_sha_mismatch",
    "head_sha_unreadable",
    "jev_threshold",
    "no_changes",
    "policy_internal",
    "product_only",
    "retirement_invalid",
    "retirement_mismatch",
    "scope_unreadable",
    "tier0_lost_count",
    "tier0_malformed",
    "tier0_missing_summary",
    "tier0_new_failure",
    "tier0_pass",
    "tier0_unavailable",
    "tier1_required",
    "trusted_checkout_changed",
    "trusted_fingerprint_unreadable",
    "trusted_separation",
    "trusted_tool_unreadable",
}
SHA_RE = re.compile(r"^[0-9a-f]{40}(?:[0-9a-f]{24})?$")


def _policy_json(value: Any) -> Tuple[Optional[Dict[str, Any]], str]:
    """Parse a verdict object or a JSON object encoded in a job output."""
    if isinstance(value, Mapping):
        return dict(value), ""
    if not isinstance(value, str) or not value.strip():
        return None, "malformed policy result (missing verdict)"
    try:
        parsed = json.loads(value)
    except ValueError:
        return None, "malformed policy result (invalid JSON)"
    return (parsed, "") if isinstance(parsed, dict) else (None, "malformed policy result (not an object)")


def _policy_result_problem(verdict: Optional[Dict[str, Any]], parse_problem: str) -> str:
    if parse_problem:
        return parse_problem
    if not isinstance(verdict, dict):
        return "malformed policy result (not an object)"
    outcome = verdict.get("outcome")
    reasons = verdict.get("reasons")
    if type(verdict.get("schema")) is not int or verdict.get("schema") != 1 or \
            outcome not in POLICY_OUTCOMES:
        return "malformed policy result (schema or outcome)"
    if not isinstance(reasons, list) or not reasons or \
            any(not isinstance(reason, str) or reason not in POLICY_REASONS for reason in reasons) or \
            len(set(reasons)) != len(reasons):
        return "malformed policy result (reasons)"
    base_sha, head_sha = verdict.get("base_sha"), verdict.get("head_sha")
    if any(extra not in {"schema", "outcome", "reasons", "base_sha", "head_sha"} for extra in verdict):
        return "malformed policy result (unexpected field)"
    if outcome == "fail":
        if base_sha not in ("", None) and not (isinstance(base_sha, str) and SHA_RE.fullmatch(base_sha)):
            return "malformed policy result (base SHA)"
        if head_sha not in ("", None) and not (isinstance(head_sha, str) and SHA_RE.fullmatch(head_sha)):
            return "malformed policy result (head SHA)"
    elif not (isinstance(base_sha, str) and SHA_RE.fullmatch(base_sha) and
              isinstance(head_sha, str) and SHA_RE.fullmatch(head_sha)):
        return "malformed policy result (SHAs)"
    if outcome == "noop" and reasons != ["product_only"]:
        return "malformed policy result (no-op proof)"
    if outcome == "hold" and "tier1_required" not in reasons:
        return "malformed policy result (hold reason)"
    if outcome == "pass" and any(reason not in {"no_changes", "tier0_pass"} for reason in reasons):
        return "malformed policy result (pass reason)"
    if outcome == "fail" and any(reason in {"no_changes", "product_only", "tier0_pass"} for reason in reasons):
        return "malformed policy result (failure reason)"
    return ""


def _policy_job(needs: Mapping[str, Mapping], name: str) -> Optional[Mapping]:
    if name != POLICY_JOB:
        return {"result": "wrong-name"}
    return needs.get(POLICY_JOB)


def _tier1_advisory(event: str, verdict: Mapping) -> bool:
    return event == "pull_request" and verdict["outcome"] == "hold" and verdict["reasons"] == ["tier1_required"]


def policy_problems(needs: Mapping[str, Mapping], event: str, verdict: Any = None,
                    parse_problem: str = "", job_name: str = POLICY_JOB,
                    expect_base_sha: str = "", expect_head_sha: str = "",
                    github_ref: str = "") -> List[str]:
    """Why policy mode fails.  Only a default-branch push is exempt."""
    if event == "push" and github_ref == "refs/heads/main":
        return []
    names = [POLICY_JOB]
    if event == "pull_request":
        names.insert(0, TIER0_EMIT_JOB)
    found: List[str] = []
    for name in names:
        job = _policy_job(needs, job_name) if name == POLICY_JOB else needs.get(name)
        label = job_name or POLICY_JOB if name == POLICY_JOB else name
        if job is None:
            found.append(f"{label}: missing from needs")
            continue
        state = str(job.get("result", ""))
        if state in ("failure", "cancelled", "skipped"):
            found.append(f"{label}: {state} (the policy result is required)")
        elif state != "success":
            found.append(f"{label}: {state or 'missing'} (the policy result is malformed)")
    if found:
        return found
    parsed, problem = _policy_json(verdict)
    problem = parse_problem or problem
    problem = _policy_result_problem(parsed, problem)
    if problem:
        return [problem]
    for label, expected, actual in (
        ("base", expect_base_sha, parsed.get("base_sha")),
        ("head", expect_head_sha, parsed.get("head_sha")),
    ):
        if not expected or not SHA_RE.fullmatch(expected):
            return [f"malformed policy request (expected {label} SHA)"]
        if actual != expected:
            return [f"malformed policy result ({label} SHA mismatch)"]
    if parsed["outcome"] in ("fail", "hold") and not _tier1_advisory(event, parsed):
        return [f"policy: {parsed['outcome']} ({', '.join(parsed['reasons'])})"]
    return []


def problems(needs: Mapping[str, Mapping], hosted_macos: bool, event: str = "pull_request",
            *, policy: Any = None, policy_aware: bool = False, policy_parse_problem: str = "",
            policy_job: str = POLICY_JOB, expect_base_sha: str = "",
            expect_head_sha: str = "", github_ref: str = "") -> List[str]:
    """Why the aggregate must fail, one line per job; empty when it may pass."""
    result: Dict[str, str] = {name: str(job.get("result", "")) for name, job in needs.items()}
    found: List[str] = []
    for name, state in sorted(result.items()):
        if state in ("failure", "cancelled"):
            found.append("%s: %s" % (name, state))
    for name in CORE:
        if result.get(name) != "success" and result.get(name) not in ("failure", "cancelled"):
            found.append("%s: %s (a core job that should run must succeed)" % (name, result.get(name, "missing")))
    for name in GATED:
        if name not in result:
            found.append("%s: missing from needs (the aggregate must list every gated job)" % name)
    for name, (scope_job, key, macos) in GATED.items():
        if name not in result or result[name] != "skipped":
            continue
        if name in PUSH_ONLY and event != "push":
            continue
        if name in PR_ONLY and event != "pull_request":
            continue
        outputs = needs.get(scope_job, {}).get("outputs", {}) or {}
        wanted = outputs.get(key) == "true"
        if wanted and not (macos and not hosted_macos):
            found.append("%s: skipped although the scope asked for it" % name)
    for name in BOTH:
        if result.get(name) not in ("success", "skipped"):
            if result.get(name) not in ("failure", "cancelled"):
                found.append("%s: %s" % (name, result.get(name, "missing")))
    if policy_aware:
        found.extend(policy_problems(
            needs, event, policy, policy_parse_problem, policy_job,
            expect_base_sha, expect_head_sha, github_ref,
        ))
    return found


def _read_policy(path: str) -> Tuple[Any, str]:
    if not path:
        return None, ""
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError:
        return None, "malformed policy result (unreadable file)"
    return _policy_json(text)


def main(argv: Optional[Sequence[str]] = None) -> int:
    """Read the context from the process settings, print the verdict, and exit 1 when it must fail."""
    parser = argparse.ArgumentParser(description="The pr-checks aggregate verdict.")
    parser.add_argument("--policy-aware", action="store_true")
    parser.add_argument("--policy-job", default=POLICY_JOB)
    parser.add_argument("--policy-result", default="", metavar="PATH")
    parser.add_argument("--expect-base-sha", default="")
    parser.add_argument("--expect-head-sha", default="")
    cli = list(argv) if argv is not None else (sys.argv[1:] if __name__ == "__main__" else [])
    args = parser.parse_args(cli)
    settings = dict(os.environ)
    needs = json.loads(settings.get("NEEDS", "{}"))
    hosted_macos = settings.get("HOSTED_MACOS", "") == "on"
    event = settings.get("EVENT", "pull_request")
    github_ref = settings.get("GITHUB_REF", "")
    aware = args.policy_aware or settings.get("POLICY_AWARE", "").lower() in ("1", "on", "true")
    policy, parse_problem = _read_policy(args.policy_result) if aware else (None, "")
    found = problems(
        needs,
        hosted_macos,
        event,
        policy=policy,
        policy_aware=aware,
        policy_parse_problem=parse_problem,
        policy_job=args.policy_job,
        expect_base_sha=args.expect_base_sha,
        expect_head_sha=args.expect_head_sha,
        github_ref=github_ref,
    )
    summary = " ".join("%s=%s" % (n, j.get("result")) for n, j in sorted(needs.items()))
    print("job results: %s" % summary)
    if found:
        print("pr-checks failed:")
        for line in found:
            print("  " + line)
        return 1
    if aware and _tier1_advisory(event, policy):
        print("policy: tier1_required (advisory); no Tier 1 pass recorded")
    print("pr-checks: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
