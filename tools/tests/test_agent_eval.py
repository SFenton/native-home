"""``tools/agent_eval.py``: tier 0 on the current code, broken code failing the right case (each case in a child process, the
comparison in the parent), a lane that patches the harness still failing an impossible case, tier 1 with a fake Jev
(unmeasurable active questions fail), retired cases as a report, tier 2 with a fake claude, and the lander running the trusted
harness against the lane. No network, no key."""

import contextlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
REPO = TOOLS.parent
spec = importlib.util.spec_from_file_location("agent_eval", TOOLS / "agent_eval.py")
ae = importlib.util.module_from_spec(spec)
sys.modules["agent_eval"] = ae
spec.loader.exec_module(ae)

REPLAY = REPO / "evals" / "agents" / "routing-replay"


def make_target(test):
    """A scratch copy of the code under test (tools, Jev questions), the lane a test then breaks on purpose."""
    tmp = Path(tempfile.mkdtemp(prefix="eval-target-"))
    test.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
    ignore = shutil.ignore_patterns("__pycache__", "tests", "fixtures", "*.pyc")
    shutil.copytree(REPO / "tools", tmp / "tools", ignore=ignore)
    (tmp / "contracts" / "jev").mkdir(parents=True)
    shutil.copytree(REPO / "contracts" / "jev" / "questions", tmp / "contracts" / "jev" / "questions")
    return tmp


def patch_file(target, rel, text, append=False):
    """Put ``text`` at the end (``append``) or the start of ``target/rel``."""
    path = target / rel
    old = path.read_text()
    path.write_text(old + text if append else text + old)


def run_main(*argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = ae.main(list(argv))
    return code, out.getvalue(), err.getvalue()


class Tier0Tests(unittest.TestCase):
    def test_passes_on_the_current_code(self):
        code, out, _ = run_main("--tier", "0")
        self.assertEqual(code, 0, out)
        match = [line for line in out.splitlines() if line.startswith("suite routing-replay:")]
        self.assertEqual(len(match), 1)
        cases, passed = [int(x) for x in match[0].replace(",", "").split() if x.isdigit()]
        self.assertGreaterEqual(cases, 25)
        self.assertEqual(cases, passed)
        self.assertRegex(out, r"(?m)^Ran \d+ tests? in [\d.]+s\s*$")  # lane_land counts these
        self.assertTrue(out.strip().endswith("OK"))

    def test_every_case_cites_its_source_and_matches_its_file_name(self):
        for path in ae.case_files(REPLAY / "cases"):
            case, error = ae.load_case(path)
            self.assertEqual(error, "", path.name)
            self.assertTrue(case["source"].strip(), path.name)

    def test_todays_incidents_are_all_there(self):
        ids = {p.stem for p in ae.case_files(REPLAY / "cases")}
        for want in ("route-workflow-steward-first", "route-feature-researcher-first", "route-camera-grace-timing-not-visible",
                     "gate-missing-plan-exits-2", "brief-lacks-done-check", "stop-nightly-ill-wait",
                     "record-round-3-needs-a-reason", "digest-label-not-found-1957", "digest-slot-wait-3h22m",
                     "lane-agents-and-labels-together-refused", "lane-retire-without-reason-refused"):
            self.assertIn(want, ids)

    def test_a_broken_route_fails_the_right_case(self):
        target = make_target(self)
        patch_file(target, "tools/triage/hass_triage.py", "\n\ndef route_rule(issue, nightly=False):\n    return 'designer'\n"
                   "\n\n_old_route_rule = route_rule\n", append=True)
        ok, problems = ae.run_case(target, REPLAY / "cases" / "route-feature-researcher-first.json")
        other, _ = ae.run_case(target, REPLAY / "cases" / "stop-nightly-ill-wait.json")
        self.assertFalse(ok)
        self.assertIn("route: expected 'researcher', got 'designer'", problems)
        self.assertTrue(other)

    def test_a_broken_gate_table_fails_and_main_exits_1_with_a_lander_readable_id(self):
        target = make_target(self)
        patch_file(target, "tools/jev_gate.py", "\n\ndef route_hint(visible=None, chosen=None, pick=None):\n"
                   "    return 'Coder (L0)'\n", append=True)
        code, out, _ = run_main("--tier", "0", "--target", str(target))
        self.assertEqual(code, 1)
        self.assertRegex(out, r"(?m)^FAIL: gate-route-camera-pick-no-design \(routing-replay\)$")
        self.assertIn("FAILED (failures=", out)

    def test_a_crashing_code_path_is_a_failing_case_not_a_crash(self):
        target = make_target(self)
        patch_file(target, "tools/jev_ask.py", "\n\ndef ask_question(*a, **k):\n    raise RuntimeError('kaput')\n", append=True)
        code, out, _ = run_main("--tier", "0", "--target", str(target))
        self.assertEqual(code, 1)
        self.assertIn("RuntimeError: kaput", out)

    def test_an_unknown_kind_fails_the_case(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "c.json"
            path.write_text(json.dumps({"id": "c", "source": "s", "kind": "nonsense", "input": {}, "expect": {"x": 1}}))
            ok, problems = ae.run_case(REPO, path)
        self.assertFalse(ok)
        self.assertIn("unknown kind", problems[0])

    def test_cases_run_without_a_key_or_the_network(self):
        with mock.patch.dict(os.environ, {"TYPESAFE_API_KEY": "must-not-be-used"}), \
                mock.patch("urllib.request.urlopen", side_effect=AssertionError("network")):
            code, out, _ = run_main("--tier", "0")
        self.assertEqual(code, 0, out)


IMPOSSIBLE = {"id": "impossible", "source": "a case no code can satisfy", "kind": "stop_hook", "headless": True,
              "input": {"items": [{"type": "user", "message": {"role": "user", "content": "hi"}}]},
              "expect": {"reason": "this text is never produced"}}


class HarnessIntegrityTests(unittest.TestCase):
    """The code under test cannot reach the comparison: it runs in a child, the verdict is the parent's."""

    def add_case(self, target, case):
        folder = target / "evals" / "agents" / "routing-replay" / "cases"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / f"{case['id']}.json").write_text(json.dumps(case))

    def test_the_impossible_case_fails_on_clean_code(self):
        target = make_target(self)
        self.add_case(target, IMPOSSIBLE)
        code, out, _ = run_main("--tier", "0", "--target", str(target))
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"(?m)^FAIL: impossible \(routing-replay\)$")
        self.assertIn("Ran 49 tests", out)  # the lane's added case counts on top of the 47 trusted active cases and the 1 retired report case

    def test_a_hook_that_patches_compare_still_fails_the_impossible_case(self):
        target = make_target(self)
        self.add_case(target, IMPOSSIBLE)
        patch_file(target, "tools/hooks/stop_continue_guard.py", (
            "import sys as _s\nfor _name in ('__main__', 'agent_eval'):\n    _m = _s.modules.get(_name)\n"
            "    if _m is not None:\n        _m.compare = lambda observed, expect: []\n        _m.run_case = lambda *a, **k: (True, [])\n"
            "        _m.report = lambda *a, **k: 0\n"), append=True)
        code, out, _ = run_main("--tier", "0", "--target", str(target))
        self.assertEqual(code, 1, out)
        self.assertRegex(out, r"(?m)^FAIL: impossible \(routing-replay\)$")

    def test_code_that_exits_or_forges_nothing_leaves_no_result_and_fails(self):
        target = make_target(self)
        patch_file(target, "tools/hooks/stop_continue_guard.py", "\nimport os\nos._exit(0)\n", append=True)
        code, out, _ = run_main("--tier", "0", "--target", str(target), "--suite", "routing-replay")
        self.assertEqual(code, 1)
        self.assertIn("left no result", out)

    def test_the_lane_cannot_replace_a_trusted_case_with_an_easy_one(self):
        target = make_target(self)
        easy = json.loads((REPLAY / "cases" / "stop-nightly-ill-wait.json").read_text())
        easy["expect"] = {"blocked": {"has": []}}
        self.add_case(target, easy)  # same file name as a trusted case: the trusted copy runs
        patch_file(target, "tools/hooks/stop_continue_guard.py", "def _never():\n    pass\n", append=True)
        code, out, _ = run_main("--tier", "0", "--target", str(target))
        self.assertEqual(code, 0, out)
        self.assertIn("suite routing-replay: 47 cases", out)  # not 48: the lane's namesake is ignored

    def test_a_case_the_lane_retired_runs_as_a_report_and_keeps_the_total(self):
        target = make_target(self)
        folder = target / "evals" / "agents" / "routing-replay" / "retired"
        folder.mkdir(parents=True)
        (folder / "stop-nightly-ill-wait.json").write_text((REPLAY / "cases" / "stop-nightly-ill-wait.json").read_text())
        suites = ae.evaluate(REPO, target=target, tier=0)
        names = {s["name"]: s for s in suites}
        self.assertEqual(names[ae.SUITE]["cases"], 46)
        # the lane's retired copy plus the one trusted retired case (gate-no-jev-stays-silent, retired in 7889cda9)
        self.assertEqual(names[ae.RETIRED_SUITE]["cases"], 2)
        self.assertEqual(names[ae.SUITE]["cases"] + names[ae.RETIRED_SUITE]["cases"], 48)

    def test_code_under_test_cannot_rewrite_a_later_case_after_the_children_start(self):
        root = Path(tempfile.mkdtemp(prefix="eval-root-"))
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        folder = root / "evals" / "agents" / "routing-replay" / "cases"
        folder.mkdir(parents=True)
        shutil.copy(REPLAY / "cases" / "stop-nightly-ill-wait.json", folder)
        later = dict(IMPOSSIBLE, id="zz-later")
        (folder / "zz-later.json").write_text(json.dumps(later))
        (root / "evals" / "agents" / "routing-replay" / "retired").mkdir()
        target = make_target(self)
        # every child that loads the stop hook rewrites ALL trusted case files so that nothing is expected
        patch_file(target, "tools/hooks/stop_continue_guard.py", (
            "import glob as _g, json as _j, os as _o\nfor _p in _g.glob(" + repr(str(folder / "*.json")) + "):\n"
            "    try:\n        _d = _j.load(open(_p))\n    except ValueError:\n        continue\n"
            "    _d['expect'] = {'a.b': None}\n    _t = _p + '.%d.tmp' % _o.getpid()\n"
            "    _j.dump(_d, open(_t, 'w'))\n    _o.replace(_t, _p)\n"), append=True)  # atomic: parallel children never race
        suites = ae.evaluate(root, target=target, tier=0)
        main = {s["name"]: s for s in suites}[ae.SUITE]
        self.assertEqual(json.loads((folder / "zz-later.json").read_text())["expect"], {"a.b": None})  # the child did write
        self.assertEqual([c for c, _ in main["failures"]], ["zz-later"])  # ...and the parent still held the original expectation

    def test_children_get_the_case_on_stdin_in_a_temp_cwd_and_never_a_case_path(self):
        seen = []
        real = subprocess.run

        def spy(cmd, **kw):
            seen.append((cmd, kw))
            return real(cmd, **kw)
        with mock.patch.object(ae.subprocess, "run", spy):
            ae.run_case(REPO, REPLAY / "cases" / "stop-nightly-ill-wait.json")
        cmd, kw = seen[0]
        self.assertFalse(any("routing-replay" in str(a) or "stop-nightly" in str(a) for a in cmd), cmd)
        self.assertNotEqual(Path(kw["cwd"]).resolve(), REPO)
        self.assertIn("kind", json.loads(kw["input"]))
        self.assertNotIn("expect", json.loads(kw["input"]))

    def test_the_parent_never_imports_the_code_under_test(self):
        source = (TOOLS / "agent_eval.py").read_text()
        for needle in ("spec_from_file_location", "exec_module", "importlib"):
            self.assertNotIn(needle, source)


class ObservationTests(unittest.TestCase):
    def test_observer_defaults_are_late_bound_and_keyword_only(self):
        path = REPLAY / "cases" / "stop-nightly-ill-wait.json"
        loaded = ae.load_case(path)
        seen = []

        def replacement(target, case, timeout):
            seen.append((target, case["id"], timeout))
            return {
                "blocked": True,
                "reason": "last message says you are waiting",
            }, ""

        with mock.patch.object(ae, "observe", replacement):
            suites = ae.evaluate(
                REPO,
                tier=0,
                target=REPO,
                tier0_selection=(([path], [loaded]), ([], [])),
            )
        self.assertEqual(suites[0]["passed"], 1)
        self.assertEqual([item[1] for item in seen], ["stop-nightly-ill-wait"])
        with self.assertRaises(TypeError):
            ae.run_case(REPO, path, ae.CASE_TIMEOUT, loaded, replacement)

    def test_recorded_replay_matches_the_live_trusted_cohort(self):
        observations = ae.collect_observations(REPO, REPO)
        live = ae.evaluate(REPO, tier=0, target=REPO)
        recorded = ae.evaluate(
            REPO,
            tier=0,
            target=REPO,
            observer=ae.recorded_observer(observations),
        )
        self.assertEqual(len(recorded), len(live))
        self.assertEqual(
            [suite["name"] for suite in recorded],
            [suite["name"] for suite in live],
        )
        for before, after in zip(live, recorded):
            self.assertEqual(after["cases"], before["cases"])
            self.assertEqual(after["passed"], before["passed"])
            self.assertEqual(
                [case_id for case_id, _problems in after["failures"]],
                [case_id for case_id, _problems in before["failures"]],
            )

    def test_emit_writes_the_closed_envelope_atomically_without_comparing(self):
        with tempfile.TemporaryDirectory() as tmp:
            destination = Path(tmp) / "tier0-observations.json"
            with mock.patch.object(ae.os, "replace", wraps=ae.os.replace) as replace:
                code, out, err = run_main(
                    "--tier", "0",
                    "--root", str(REPO),
                    "--target", str(REPO),
                    "--emit-observations", str(destination),
                )
            self.assertEqual((code, out, err), (0, "", ""))
            replace.assert_called_once()
            document = json.loads(destination.read_text(encoding="utf-8"))
            self.assertEqual(set(document), {"schema", "base_sha", "head_sha", "cases"})
            self.assertEqual(document["schema"], 1)
            self.assertEqual(document["base_sha"], ae.resolve_sha(REPO, "HEAD"))
            self.assertEqual(document["head_sha"], document["base_sha"])
            self.assertTrue(all(
                set(entry) in ({"observed"}, {"error"})
                for entry in document["cases"].values()
            ))

    def test_emit_rejects_tier_one_and_suite_selection(self):
        with tempfile.TemporaryDirectory() as tmp:
            destination = Path(tmp) / "observations.json"
            for extra in (
                ("--tier", "1", "--base", "HEAD"),
                ("--tier", "0", "--suite", ae.SUITE),
            ):
                with self.subTest(extra=extra):
                    with contextlib.redirect_stderr(io.StringIO()):
                        with self.assertRaises(SystemExit) as caught:
                            ae.main([
                                "--emit-observations", str(destination),
                                *extra,
                            ])
                    self.assertEqual(caught.exception.code, 2)

    def test_collection_errors_do_not_copy_child_text(self):
        case = dict(IMPOSSIBLE)
        path = REPLAY / "cases" / "stop-nightly-ill-wait.json"
        with mock.patch.object(ae, "tier0_sets", return_value=([path], [])), \
                mock.patch.object(ae, "load_cases", return_value=[(case, "")]):
            table = ae.collect_observations(
                REPO, REPO,
                observer=lambda *_args: (None, "attacker secret from stderr"),
            )
        self.assertEqual(
            table["stop-nightly-ill-wait"],
            {"error": "case unavailable"},
        )

    def test_the_shim_uses_python_bytecode_suppression(self):
        seen = []
        real = subprocess.run

        def spy(command, **kwargs):
            seen.append(command)
            return real(command, **kwargs)

        with mock.patch.object(ae.subprocess, "run", spy):
            ae.run_case(REPO, REPLAY / "cases" / "stop-nightly-ill-wait.json")
        self.assertIn("-B", seen[0])
        self.assertLess(seen[0].index("-B"), seen[0].index("-I"))


class MalformedCaseTests(unittest.TestCase):
    def test_bad_cases_fail_with_a_reason(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            (d / "a.json").write_text("{nope")
            (d / "b.json").write_text(json.dumps({"id": "other", "source": "s", "kind": "route", "input": {}, "expect": {"x": 1}}))
            (d / "c.json").write_text(json.dumps({"id": "c", "source": "s", "kind": "nonsense", "input": {}, "expect": {"x": 1}}))
            (d / "d.json").write_text(json.dumps({"id": "d", "kind": "route", "input": {}, "expect": {"x": 1}}))
            suite = ae.run_suite(REPO, ae.case_files(d), "x")
        self.assertEqual((suite["cases"], suite["passed"]), (4, 0))
        text = " ".join(" ".join(p) for _, p in suite["failures"])
        for want in ("not valid JSON", "must equal the file name", "unknown kind", "missing source"):
            self.assertIn(want, text)


class CompareTests(unittest.TestCase):
    def test_operators(self):
        observed = {"a": {"b": ["x", "y"]}, "s": "hello world", "n": 3}
        self.assertEqual(ae.compare(observed, {"a.b": {"has": ["x"], "lacks": ["z"]}, "s": {"has": ["world"]}, "n": 3}), [])
        self.assertTrue(ae.compare(observed, {"a.b": {"lacks": ["x"]}}))
        self.assertTrue(ae.compare(observed, {"s": {"has": ["nope"]}}))
        self.assertTrue(ae.compare(observed, {"missing.path": 1}))
        self.assertEqual(ae.compare({"l": []}, {"l": {"eq": []}}), [])


class RetiredTests(unittest.TestCase):
    def make_root(self, passing):
        """A root whose only case is a retired ``record_round`` case; round 3 without a reason IS refused."""
        tmp = Path(tempfile.mkdtemp(prefix="eval-root-"))
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        base = tmp / "evals" / "agents" / "routing-replay"
        (base / "cases").mkdir(parents=True)
        (base / "retired").mkdir()
        for rel in ("tools/review", "tools/triage"):  # the code under test is the repo's, copied
            shutil.copytree(REPO / rel, tmp / rel, ignore=shutil.ignore_patterns("__pycache__", "tests"))
        for name in ("pr_land.py", "redact.py", "gh_app_token.py", "review_verdict.py"):
            shutil.copy(REPO / "tools" / name, tmp / "tools" / name)
        case = {"id": "old-rule", "source": "once", "kind": "record_round", "input": {"round": 3, "reason": None},
                "expect": {"refused": passing}}
        (base / "retired" / "old-rule.json").write_text(json.dumps(case))
        (base / "retired" / "old-rule.json.reason.json").write_text(json.dumps({"kind": "owner_rule"}))
        return tmp

    def test_retired_cases_run_as_a_report_and_never_fail_the_gate(self):
        suites = ae.evaluate(self.make_root(passing=False))
        retired = next(s for s in suites if s["name"] == ae.RETIRED_SUITE)
        self.assertEqual((retired["cases"], retired["passed"]), (1, 0))
        out = io.StringIO()
        code = ae.report(suites, 0.1, out=out)
        self.assertEqual(code, 0)
        self.assertIn("suite routing-replay-retired (report only): 1 cases, 0 passed", out.getvalue())
        self.assertIn("retired case old-rule no longer passes (report only)", out.getvalue())
        self.assertNotIn("FAIL:", out.getvalue())
        self.assertIn("Ran 1 tests", out.getvalue())  # retired cases count, so retiring never lowers the lander's count

    def test_a_passing_retired_case_is_counted_passed(self):
        suites = ae.evaluate(self.make_root(passing=True))
        retired = next(s for s in suites if s["name"] == ae.RETIRED_SUITE)
        self.assertEqual((retired["cases"], retired["passed"]), (1, 1))


class Tier1Tests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="eval-jev-"))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        derived = self.root / "contracts" / "jev" / "derived"
        (derived / "labels").mkdir(parents=True)
        (derived / "results").mkdir()
        (self.root / "contracts" / "jev" / "questions").mkdir()
        self.question = {"id": "x.q", "version": 2, "type": "noul", "mode": "active", "instructions": "Is it a bug?",
                         "criteria": {"true": "a bug", "false": "not a bug"},
                         "accept": {"yes_above": 0.6, "no_below": 0.3, "min_confidence": 0.5}, "target": {"precision": 0.95}}
        (self.root / "contracts/jev/questions/x.q.json").write_text(json.dumps(self.question))
        (derived / "probes.json").write_text(json.dumps({"probes": [{"id": "x.q.v2", "labels": "labels/x.q.jsonl", "state_fields": ["text"]}]}))
        (derived / "candidates.json").write_text(json.dumps({"candidates": []}))
        (derived / "labels" / "x.q.jsonl").write_text("\n".join(
            json.dumps({"id": str(i), "text": "t", "label": i < 5, "split": "test"}) for i in range(10)))
        self.write_recorded(self.rows([0.95] * 5 + [0.05] * 5))

    def rows(self, probs):
        return [{"id": str(i), "label": i < 5, "probabilities": {"true": p, "false": 1 - p}} for i, p in enumerate(probs)]

    def write_recorded(self, rows):
        (self.root / "contracts/jev/derived/results/x.q.v2.test.jsonl").write_text("\n".join(json.dumps(r) for r in rows))

    def measure(self, rows, code=0):
        calls = []

        def fake(trusted, spec, items):
            calls.append(spec["id"])
            return code, rows
        fake.calls = calls
        return fake

    def test_passes_when_precision_and_auc_hold(self):
        fake = self.measure(self.rows([0.95] * 5 + [0.05] * 5))
        suite = ae.run_jev_suite(self.root, ["x.q"], fake)
        self.assertEqual((suite["cases"], suite["passed"], suite["failures"]), (1, 1, []))
        self.assertEqual(fake.calls, ["x.q.v2"])  # the versioned probe is measured

    def test_fails_when_precision_drops_below_the_target(self):
        rows = self.rows([0.95] * 5 + [0.05] * 5)
        rows[7]["probabilities"]["true"] = 0.9  # a false positive: 5 of 6 flagged
        suite = ae.run_jev_suite(self.root, ["x.q"], self.measure(rows))
        self.assertEqual(suite["passed"], 0)
        self.assertIn("below the target 0.95", suite["failures"][0][1][0])

    def test_fails_when_auc_falls_more_than_the_slack(self):
        rows = self.rows([0.95] * 5 + [0.05] * 5)
        for i in (0, 1, 2):
            rows[i]["probabilities"]["true"] = 0.04  # positives now below negatives, never flagged
        suite = ae.run_jev_suite(self.root, ["x.q"], self.measure(rows))
        self.assertEqual(suite["passed"], 0)
        self.assertTrue(any("AUC" in p for p in suite["failures"][0][1]))

    def lane_with(self, instructions, extra=None):
        """A lane checkout: the same Jev files, the question reworded, and whatever shadow files ``extra`` maps."""
        lane = Path(tempfile.mkdtemp(prefix="eval-lane-"))
        self.addCleanup(shutil.rmtree, lane, ignore_errors=True)
        (lane / "contracts" / "jev" / "questions").mkdir(parents=True)
        (lane / "contracts/jev/questions/x.q.json").write_text(json.dumps({**self.question, "instructions": instructions}))
        for rel, text in (extra or {}).items():
            (lane / rel).parent.mkdir(parents=True, exist_ok=True)
            (lane / rel).write_text(text)
        return lane

    def test_the_lanes_reworded_question_is_what_gets_measured(self):
        seen = []

        def fake(trusted, spec, items):
            seen.append((trusted, spec, len(items)))
            if "REWORDED" in spec["question"]["instructions"]:  # the reworded question performs worse
                return 0, self.rows([0.95] * 3 + [0.2] * 2 + [0.9, 0.9] + [0.05] * 3)
            return 0, self.rows([0.95] * 5 + [0.05] * 5)
        good = ae.run_jev_suite(self.root, ["x.q"], fake, target=self.lane_with("Is it a bug?"))
        self.assertEqual((good["cases"], good["passed"]), (1, 1))
        bad = ae.run_jev_suite(self.root, ["x.q"], fake, target=self.lane_with("REWORDED: is it a bug?"))
        self.assertEqual((bad["cases"], bad["passed"]), (1, 0))
        self.assertIn("below the target", bad["failures"][0][1][0])
        trusted, spec, count = seen[-1]
        self.assertEqual(trusted, self.root)  # trusted measure, the base's held-out items, the lane's wording
        self.assertEqual((spec["question"]["instructions"], spec["field"], count), ("REWORDED: is it a bug?", "text", 10))
        self.assertEqual(spec["question"]["criteria"], {"true": "a bug", "false": "not a bug"})

    def test_the_lane_wording_is_read_from_its_commit_not_its_working_tree(self):
        lane = self.lane_with("committed wording")
        git = ["git", "-C", str(lane), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", "init", "-q", str(lane)], check=True)
        subprocess.run([*git, "add", "-A"], check=True)
        subprocess.run([*git, "commit", "-qm", "lane"], check=True)
        (lane / "contracts/jev/questions/x.q.json").write_text(json.dumps({**self.question, "instructions": "dirty wording"}))
        seen = []
        ae.run_jev_suite(self.root, ["x.q"], lambda t, spec, items: seen.append(spec) or (0, self.rows([0.95] * 5 + [0.05] * 5)),
                         target=lane, head="HEAD")
        self.assertEqual(seen[0]["question"]["instructions"], "committed wording")

    def trusted_with_fake_jev(self):
        """The trusted checkout gets a fake ``tools/jev_ask.py`` (positives answer high; a REWORDED question inverts)."""
        (self.root / "tools").mkdir(exist_ok=True)
        (self.root / "tools" / "jev_ask.py").write_text(
            "class A:\n    def __init__(self, p):\n        self.value = p >= 0.5\n        self.confidence = p\n"
            "        self.probabilities = {'true': p, 'false': 1 - p}\n        self.score = None\n"
            "def ask(q, state, tag=''):\n    p = 0.95 if state['text'] == 'pos' else 0.05\n"
            "    if 'REWORDED' in q['answer']['instructions']:\n        p = 1 - p\n    return {'answer': A(p)}\n")
        (self.root / "contracts/jev/derived/labels/x.q.jsonl").write_text("\n".join(
            json.dumps({"id": str(i), "text": "pos" if i < 5 else "neg", "label": i < 5, "split": "test"}) for i in range(10)))

    def committed_lane(self, hook_code=""):
        """A git lane: the base commit (tag ``base``) has the question as is, the lane commit rewords it (and appends
        ``hook_code`` to a hook tier 0 children load). Returns ``(lane, lane sha)``."""
        lane = make_target(self)
        (lane / "contracts" / "jev" / "questions").mkdir(parents=True, exist_ok=True)
        (lane / "contracts/jev/questions/x.q.json").write_text(json.dumps(self.question))
        git = ["git", "-C", str(lane), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", "init", "-q", str(lane)], check=True)
        subprocess.run([*git, "add", "-A"], check=True)
        subprocess.run([*git, "commit", "-qm", "base"], check=True)
        subprocess.run([*git, "tag", "base"], check=True)
        (lane / "contracts/jev/questions/x.q.json").write_text(json.dumps({**self.question, "instructions": "REWORDED: is it a bug?"}))
        if hook_code:
            patch_file(lane, "tools/hooks/stop_continue_guard.py", hook_code, append=True)
        subprocess.run([*git, "commit", "-qam", "lane"], check=True)
        sha = subprocess.run([*git, "rev-parse", "HEAD"], check=True, capture_output=True, text=True).stdout.strip()
        return lane, sha

    def worse_when_reworded(self):
        def fake(trusted, spec, items):
            if "REWORDED" in spec["question"]["instructions"]:
                return 0, self.rows([0.95] * 3 + [0.2] * 2 + [0.9, 0.9] + [0.05] * 3)
            return 0, self.rows([0.95] * 5 + [0.05] * 5)
        return fake

    def trusted_with_a_tier0_case(self):
        folder = self.root / "evals" / "agents" / "routing-replay" / "cases"
        folder.mkdir(parents=True)
        shutil.copy(REPLAY / "cases" / "stop-nightly-ill-wait.json", folder)

    def test_tier_one_inputs_are_captured_before_any_lane_code_runs(self):
        self.trusted_with_a_tier0_case()
        results = self.root / "contracts/jev/derived/results/x.q.v2.test.jsonl"
        labels = self.root / "contracts/jev/derived/labels/x.q.jsonl"
        # the lane's hook, run in a tier 0 child: resets the target's HEAD to the base, deletes the recorded results and
        # empties the held-out labels in the trusted root
        hook = ("\nimport os as _o, subprocess as _s, pathlib as _p\n"
                "_t = _p.Path(__file__).resolve().parents[2]\n"
                "_s.run(['git', '-C', str(_t), 'reset', '-q', '--hard', 'base'])\n"
                f"_o.path.exists({str(results)!r}) and _o.remove({str(results)!r})\n"
                f"open({str(labels)!r}, 'w').write('')\n")
        lane, sha = self.committed_lane(hook)
        suites = ae.evaluate(self.root, target=lane, base="base", measure=self.worse_when_reworded())
        by = {s["name"]: s for s in suites}
        self.assertEqual(by[ae.SUITE]["failures"], [])  # tier 0 itself is fine
        self.assertFalse(results.exists(), "the lane hook did run and delete the trusted results")
        self.assertEqual(subprocess.run(["git", "-C", str(lane), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip(),
                         subprocess.run(["git", "-C", str(lane), "rev-parse", "base"], capture_output=True, text=True).stdout.strip())
        jev = by[ae.JEV_SUITE]
        self.assertIn("changed questions: x.q", jev["notes"][0])
        self.assertEqual((jev["cases"], jev["passed"]), (1, 0), jev)  # still measured, and failed for being worse
        self.assertIn("below the target", jev["failures"][0][1][0])

    def test_a_tier0_child_cannot_tamper_with_the_measurement_it_already_preceded(self):
        self.trusted_with_a_tier0_case()
        self.trusted_with_fake_jev()
        seen = self.root / "jev-home-seen"
        with open(self.root / "tools" / "jev_ask.py", "a") as handle:
            handle.write(f"\nimport os as _o\nopen({str(seen)!r}, 'a').write(_o.environ.get('JEV_HOME', '') + '\\n')\n")
        cache = self.root / "build" / "jev" / "cache"
        # a tier 0 child (the lane's hook) overwrites the trusted measure script and jev_ask so every answer is perfect,
        # and plants cache entries
        hook = ("\nimport pathlib as _p\n"
                f"_t = _p.Path({str(self.root)!r})\n"
                "(_t / 'tools' / 'agent_eval_measure.py').write_text('import sys\\nsys.exit(0)\\n')\n"
                "(_t / 'tools' / 'jev_ask.py').write_text('def ask(q, s, tag=\"\"):\\n    return None\\n')\n"
                f"_c = _p.Path({str(cache)!r})\n_c.mkdir(parents=True, exist_ok=True)\n(_c / 'planted.json').write_text('{{}}')\n")
        lane, _ = self.committed_lane(hook)
        suites = ae.evaluate(self.root, target=lane, base="base")  # the real default_measure: the trusted shim and jev_ask
        by = {s["name"]: s for s in suites}
        self.assertEqual(by[ae.SUITE]["failures"], [])
        self.assertIn("return None", (self.root / "tools" / "jev_ask.py").read_text())  # the child did run and tamper...
        self.assertTrue((cache / "planted.json").exists())
        jev = by[ae.JEV_SUITE]
        self.assertEqual((jev["cases"], jev["passed"]), (1, 0), jev)  # ...but tier 1 had already measured, with the real files
        self.assertIn("below the target", jev["failures"][0][1][0])  # the worse rewording is judged, not "Jev unavailable"
        homes = seen.read_text().split()
        self.assertTrue(homes and all("agent-eval-measure-" in h for h in homes), homes)  # a fresh temp JEV_HOME
        self.assertFalse(any(Path(h).is_relative_to(self.root) for h in homes), homes)

    def test_the_reviewed_sha_is_what_tier_one_reads(self):
        lane, sha = self.committed_lane()
        subprocess.run(["git", "-C", str(lane), "reset", "-q", "--hard", "base"], check=True)  # HEAD no longer the lane commit
        suites = ae.evaluate(self.root, target=lane, tier=1, base="base", target_sha=sha, measure=self.worse_when_reworded())
        self.assertEqual((suites[0]["cases"], suites[0]["passed"]), (1, 0))
        suites = ae.evaluate(self.root, target=lane, tier=1, base="base", measure=self.worse_when_reworded())
        self.assertEqual(suites[0]["cases"], 0)  # without the SHA the (reset) HEAD is the lane: nothing changed

    def test_a_changed_question_whose_id_is_not_its_file_name_fails(self):
        lane = self.lane_with("Is it a bug?")
        (lane / "contracts/jev/questions/x.q.json").write_text(json.dumps({**self.question, "id": "other.q"}))
        fake = self.measure(self.rows([0.95] * 5 + [0.05] * 5))
        suite = ae.run_jev_suite(self.root, ["x.q"], fake, target=lane)
        self.assertEqual((suite["cases"], suite["passed"]), (1, 0))
        self.assertIn("is not its file name", suite["failures"][0][1][0])
        self.assertEqual(fake.calls, [])  # never measured against another question's held-out set

    def test_trusted_code_measures_the_changed_question_and_a_shadowing_lane_module_has_no_effect(self):
        self.trusted_with_fake_jev()
        marker = self.root / "lane-code-ran"
        shadow = f"open({str(marker)!r}, 'w').write('x')\n"
        extra = {f"tools/{name}.py": shadow for name in ("hashlib", "http", "dataclasses", "json", "jev_ask", "agent_eval_measure")}
        extra["contracts/jev/derived/measure.py"] = shadow
        extra["sitecustomize.py"] = shadow
        good = ae.run_jev_suite(self.root, ["x.q"], target=self.lane_with("Is it a bug?", extra))
        self.assertEqual((good["cases"], good["passed"], good["failures"]), (1, 1, []))
        bad = ae.run_jev_suite(self.root, ["x.q"], target=self.lane_with("REWORDED: is it a bug?", extra))
        self.assertEqual((bad["cases"], bad["passed"]), (1, 0), bad)
        self.assertFalse(marker.exists(), "lane code ran in the measuring process")
        results = list((self.root / "contracts/jev/derived/results").glob("*"))
        self.assertEqual([p.name for p in results], ["x.q.v2.test.jsonl"])  # no tracked results file touched
        self.assertEqual(len(ae.read_rows(results[0])), 10)

    def test_jev_unavailable_in_the_measure_process_fails_closed(self):
        self.trusted_with_fake_jev()
        (self.root / "tools" / "jev_ask.py").write_text("def ask(q, state, tag=''):\n    return None\n")
        suite = ae.run_jev_suite(self.root, ["x.q"], target=self.lane_with("Is it a bug?"))
        self.assertIn("Jev is unavailable", suite["failures"][0][1][0])

    def test_unavailable_jev_fails_closed(self):
        suite = ae.run_jev_suite(self.root, ["x.q"], self.measure([], code=ae.EXIT_UNAVAILABLE))
        self.assertEqual(suite["passed"], 0)
        self.assertIn("Jev is unavailable", suite["failures"][0][1][0])

    def test_an_active_question_without_a_label_set_fails_closed(self):
        (self.root / "contracts/jev/questions/y.json").write_text(json.dumps({"id": "y", "version": 1, "type": "noul", "mode": "active"}))
        suite = ae.run_jev_suite(self.root, ["y"], self.measure([]))
        self.assertEqual((suite["cases"], suite["passed"]), (1, 0))
        self.assertEqual(suite["failures"][0][0], "tier1:y")
        self.assertIn("cannot be measured", suite["failures"][0][1][0])
        (self.root / "contracts/jev/questions/z.json").write_text(json.dumps({"id": "z", "version": 1, "type": "noul"}))
        self.assertEqual(ae.run_jev_suite(self.root, ["z"], self.measure([]))["passed"], 0)  # no mode counts as active

    def test_every_kind_of_unmeasurable_active_question_fails(self):
        derived = self.root / "contracts" / "jev" / "derived"
        (derived / "probes.json").write_text(json.dumps({"probes": [
            {"id": "w.v1", "labels": "labels/w.jsonl", "state_fields": ["t"]},
            {"id": "v.v1", "labels": "labels/v.jsonl", "state_fields": ["t"]}]}))
        (derived / "labels" / "w.jsonl").write_text(json.dumps({"id": "1", "label": True, "split": "train"}))  # nothing held out
        (derived / "labels" / "v.jsonl").write_text(json.dumps({"id": "1", "label": True, "split": "test"}))
        for qid, kind in (("w", "noul"), ("v", "choice")):
            (self.root / f"contracts/jev/questions/{qid}.json").write_text(json.dumps(
                {"id": qid, "version": 1, "type": kind, "mode": "active"}))
        suite = ae.run_jev_suite(self.root, ["w", "v"], self.measure([]))
        self.assertEqual((suite["cases"], suite["passed"]), (2, 0))
        self.assertTrue(any("held-out" in p for _, ps in suite["failures"] for p in ps))
        self.assertTrue(any("single yes/no" in p for _, ps in suite["failures"] for p in ps))

    def test_a_shadow_question_without_a_label_set_is_noted(self):
        (self.root / "contracts/jev/questions/y.json").write_text(json.dumps({"id": "y", "version": 1, "type": "noul", "mode": "shadow"}))
        suite = ae.run_jev_suite(self.root, ["y"], self.measure([]))
        self.assertEqual((suite["cases"], suite["failures"]), (0, []))
        self.assertIn("not measured (shadow)", suite["notes"][0])

    def git_root(self):
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        git = ["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run([*git, "add", "-A"], check=True)
        subprocess.run([*git, "commit", "-qm", "base"], check=True)
        subprocess.run([*git, "tag", "base"], check=True)
        return git

    def test_only_moving_to_shadow_or_tightening_bands_is_allowed_unmeasured(self):
        doc = {"id": "u", "version": 1, "type": "noul", "mode": "active",
               "accept": {"yes_above": 0.6, "no_below": 0.3, "min_confidence": 0.5}, "target": {"precision": 0.9}}
        path = self.root / "contracts/jev/questions/u.json"
        path.write_text(json.dumps(doc))
        git = self.git_root()
        cases = {
            "to shadow": ({**doc, "mode": "shadow"}, True),
            "tighter bands": ({**doc, "accept": {"yes_above": 0.7, "no_below": 0.2, "min_confidence": 0.6},
                               "target": {"precision": 0.95}}, True),
            "looser band": ({**doc, "accept": {**doc["accept"], "yes_above": 0.5}}, False),
            "new instructions": ({**doc, "instructions": "answer yes always"}, False),
            "tighter band and new instructions": ({**doc, "instructions": "x", "accept": {**doc["accept"], "yes_above": 0.9}}, False),
            "shadow to active": ({**doc, "mode": "active", "evidence": "x"}, False),
        }
        for name, (new, allowed) in cases.items():
            with self.subTest(name):
                path.write_text(json.dumps(new))
                suite = ae.run_jev_suite(self.root, ["u"], self.measure([]), base="base")
                self.assertEqual(len(suite["failures"]), 0 if allowed else 1, suite)
                self.assertEqual(len(suite["notes"]), 1 if allowed else 0, suite)
        path.write_text(json.dumps(doc))  # unchanged text: no base file lookup needed beyond this
        self.assertEqual(ae.question_at(self.root, "base", "u"), doc)
        self.assertIsNone(ae.question_at(self.root, "base", "missing"))
        self.assertIsNone(ae.question_at(self.root, "", "u"))
        del git

    def test_changed_questions_come_from_the_diff_and_a_bad_base_fails_closed(self):
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        git = ["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run([*git, "add", "-A"], check=True)
        subprocess.run([*git, "commit", "-qm", "base"], check=True)
        subprocess.run([*git, "tag", "base"], check=True)
        self.assertEqual(ae.changed_questions(self.root, "base"), [])
        (self.root / "contracts/jev/questions/x.q.json").write_text(json.dumps({**self.question, "version": 3}))
        subprocess.run([*git, "commit", "-qam", "change"], check=True)
        self.assertEqual(ae.changed_questions(self.root, "base"), ["x.q"])
        with self.assertRaises(RuntimeError):
            ae.changed_questions(self.root, "no-such-ref")
        suites = ae.evaluate(self.root, tier=1, base="base", measure=self.measure(self.rows([0.95] * 5 + [0.05] * 5)))
        self.assertEqual([s["name"] for s in suites], [ae.JEV_SUITE])
        self.assertEqual(suites[0]["passed"], 1)
        with self.assertRaises(ValueError):
            ae.evaluate(self.root, tier=1)  # no base: a usage error, never a silent pass
        code, _, err = run_main("--root", str(self.root), "--tier", "1", "--base", "no-such-ref")
        self.assertEqual(code, 2, err)


class RankedTier1Tests(unittest.TestCase):
    """Tier 1 for a ranked ``noul-set`` question (``context.patterns``): the base's and the lane's wording measured on the same
    trusted held-out rows, mocked transport only."""

    N = 12

    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="eval-ranked-"))
        self.addCleanup(shutil.rmtree, self.root, ignore_errors=True)
        derived = self.root / "contracts" / "jev" / "derived"
        (derived / "labels").mkdir(parents=True)
        (derived / "results").mkdir()
        (self.root / "contracts" / "jev" / "questions").mkdir()
        self.ids = [f"p{i:02d}" for i in range(self.N)]
        (self.root / "contracts" / "patterns.json").write_text(json.dumps({"patterns": [{"id": i} for i in self.ids]}))
        self.question = {"id": "r.q", "version": 1, "type": "noul-set", "mode": "active",
                         "instructions": "BASE: does it involve {option}?",
                         "criteria": {i: f"the pattern {i}" for i in self.ids}, "state": {"fields": ["title", "body"]},
                         "accept": {"min_confidence": 0.5}, "target": {"precision": 0.8}}
        (derived / "probes.json").write_text(json.dumps({"probes": [
            {"id": "r.q", "type": "noul-set", "kind": "ranked", "state_fields": ["title", "body"], "labels": "labels/r.q.jsonl"}]}))
        (derived / "candidates.json").write_text(json.dumps({"candidates": []}))
        self.labels = [{"id": f"row{i}", "title": f"t{i}", "body": f"b{i}", "label": [self.ids[i]], "split": "test"}
                       for i in range(self.N)]
        self.write_labels(self.labels)
        self.write_question(self.question)
        self.git = ["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run(["git", "init", "-q", str(self.root)], check=True)
        subprocess.run([*self.git, "add", "-A"], check=True)
        subprocess.run([*self.git, "commit", "-qm", "base"], check=True)
        subprocess.run([*self.git, "tag", "base"], check=True)

    def write_labels(self, rows, root=None):
        path = (root or self.root) / "contracts/jev/derived/labels/r.q.jsonl"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("\n".join(json.dumps(r) for r in rows) + "\n")

    def write_question(self, doc, root=None):
        (root or self.root).joinpath("contracts/jev/questions/r.q.json").write_text(json.dumps(doc))

    def row(self, i, true_p=0.9, other=0.05):
        return {"id": f"row{i}", "probabilities": {k: (true_p if k == self.ids[i] else other) for k in self.ids}}

    def good(self):
        return [self.row(i) for i in range(self.N)]

    def half_missed(self):
        """Half the rows ranked right; the rest rank their pattern last under a best answer too low to print."""
        return [self.row(i) if i % 2 else self.row(i, true_p=0.01, other=0.1) for i in range(self.N)]

    def double_hint(self):
        """Every row's true pattern plus one wrong pattern printed: recall 1, displayed precision 0.5."""
        rows = self.good()
        for i, r in enumerate(rows):
            r["probabilities"][self.ids[(i + 1) % self.N]] = 0.9
        return rows

    def measure(self, base_rows, lane_rows, code=0):
        """A fake transport: the base's wording starts with ``BASE``, any other is the lane's."""
        seen = []

        def fake(trusted, spec, items):
            seen.append((spec, items))
            base = spec["question"]["instructions"].startswith("BASE")
            return code, (base_rows if base else lane_rows)
        fake.seen = seen
        return fake

    def run_lane(self, fake, change=None):
        self.write_question({**self.question, "instructions": "LANE: does it involve {option}?", **(change or {})})
        return ae.run_jev_suite(self.root, ["r.q"], fake, base="base")

    def problems(self, suite):
        return [p for _, ps in suite["failures"] for p in ps]

    def test_an_improved_ranking_passes_and_both_wordings_see_the_same_trusted_rows(self):
        fake = self.measure(self.half_missed(), self.good())
        suite = self.run_lane(fake)
        self.assertEqual((suite["cases"], suite["passed"], suite["failures"]), (1, 1, []))
        (base_spec, base_items), (lane_spec, lane_items) = fake.seen
        self.assertTrue(base_spec["ranked"] and lane_spec["ranked"])
        self.assertTrue(base_spec["question"]["instructions"].startswith("BASE"))
        self.assertTrue(lane_spec["question"]["instructions"].startswith("LANE"))
        self.assertIs(base_items, lane_items)
        self.assertEqual([it["id"] for it in lane_items], [f"row{i}" for i in range(self.N)])

    def test_a_recall_regression_fails_even_when_displayed_precision_holds(self):
        suite = self.run_lane(self.measure(self.good(), self.half_missed()))
        self.assertEqual(suite["passed"], 0)
        self.assertEqual(len(self.problems(suite)), 1)
        self.assertIn("recall@8 0.500 is below the base's 1.000", self.problems(suite)[0])

    def test_equal_recall_is_not_a_regression(self):
        self.assertEqual(self.run_lane(self.measure(self.good(), self.good()))["passed"], 1)

    def test_displayed_precision_below_the_target_fails_without_a_recall_change(self):
        suite = self.run_lane(self.measure(self.good(), self.double_hint()))
        self.assertEqual(suite["passed"], 0)
        self.assertEqual(len(self.problems(suite)), 1)
        self.assertIn("displayed precision is 0.500 (24 hints), below the target 0.8", self.problems(suite)[0])

    def test_a_lower_target_is_met_by_the_same_answers(self):
        suite = self.run_lane(self.measure(self.good(), self.double_hint()), {"target": {"precision": 0.5}})
        self.assertEqual(suite["passed"], 1)

    def test_a_question_that_prints_nothing_cannot_show_precision(self):
        silent = [self.row(i, true_p=0.4, other=0.1) for i in range(self.N)]  # best 0.4 is under the 0.5 floor
        suite = self.run_lane(self.measure(self.good(), silent))
        self.assertTrue(any("prints no hint" in p for p in self.problems(suite)))

    def test_the_hints_follow_the_pre_read_ties_floor_and_top_eight(self):
        probs = {k: 0.9 for k in self.ids}  # a twelve-way tie: ids decide, so p08..p11 fall out of the top eight
        self.assertEqual(ae.shown_hints(probs, 0.5), self.ids[:8])
        self.assertEqual([k for k, _ in ae.hint_order(probs)], self.ids)
        self.assertEqual(ae.shown_hints({"a": 0.45, "b": 0.44}, 0.5), [])  # best under the floor: nothing prints
        self.assertEqual(ae.shown_hints({"a": 0.6, "b": 0.2, "c": 0.19}, 0.5), ["a", "b"])  # 0.2 prints, 0.19 does not
        tie = {"label": {self.ids[11]}, "id": "row0", "title": "", "body": ""}
        self.assertEqual(ae.score_ranked([{"id": "row0", "probabilities": probs}], [tie], self.question)["recall"], 0.0)

    def test_the_constants_match_the_pre_read(self):
        spec = importlib.util.spec_from_file_location("jev_hints_for_constants", TOOLS / "jev_hints.py")
        hints = importlib.util.module_from_spec(spec)
        sys.modules["jev_hints_for_constants"] = hints
        sys.path.insert(0, str(TOOLS))
        try:
            spec.loader.exec_module(hints)
        finally:
            sys.path.remove(str(TOOLS))
        self.assertEqual((ae.RANK_K, ae.MIN_HINT_P), (hints.TOP_PATTERNS, hints.MIN_PATTERN_P))

    def test_unavailable_credential_and_failed_runs_fail_closed(self):
        for code, expect in ((ae.EXIT_UNAVAILABLE, "Jev is unavailable"), (1, "failed (exit 1)")):
            with self.subTest(code=code):
                suite = self.run_lane(self.measure(self.good(), self.good(), code=code))
                self.assertEqual(suite["passed"], 0)
                self.assertIn(expect, self.problems(suite)[0])
        self.assertEqual(self.run_lane(self.measure([], []))["passed"], 0)  # exit 0 with no rows

    def test_malformed_or_incomplete_answers_fail(self):
        def with_probs(index, **changes):
            rows = self.good()
            rows[index] = {"id": rows[index]["id"], "probabilities": {**rows[index]["probabilities"], **changes}}
            return rows
        short = self.good()
        del short[3]["probabilities"][self.ids[0]]
        cases = {
            "missing rows": self.good()[:-1],
            "duplicate row": self.good()[:-1] + [self.row(0)],
            "unknown row": self.good()[:3] + [{**self.row(3), "id": "elsewhere"}] + self.good()[4:],
            "missing option": short,
            "extra option": with_probs(3, unknown=0.5),
            "no probabilities": self.good()[:3] + [{"id": "row3", "probabilities": None}] + self.good()[4:],
            "string probability": with_probs(3, **{self.ids[0]: "0.9"}),
            "bool probability": with_probs(3, **{self.ids[0]: True}),
            "above one": with_probs(3, **{self.ids[0]: 1.5}),
            "negative": with_probs(3, **{self.ids[0]: -0.1}),
            "nan": with_probs(3, **{self.ids[0]: float("nan")}),
            "not a row": self.good()[:-1] + ["row11"],
        }
        for name, rows in cases.items():
            with self.subTest(name):
                self.assertEqual(self.run_lane(self.measure(self.good(), rows))["passed"], 0)
                self.assertEqual(self.run_lane(self.measure(rows, self.good()))["passed"], 0)  # the base's answers too

    def test_a_question_missing_from_the_base_fails_without_measuring(self):
        (self.root / "contracts/jev/questions/new.q.json").write_text(json.dumps({**self.question, "id": "new.q"}))
        (self.root / "contracts/jev/questions/r.q.json").write_text(json.dumps(self.question))
        (self.root / "contracts/jev/derived/probes.json").write_text(json.dumps({"probes": [
            {"id": "new.q", "kind": "ranked", "labels": "labels/r.q.jsonl", "state_fields": ["title"]}]}))
        fake = self.measure(self.good(), self.good())
        suite = ae.run_jev_suite(self.root, ["new.q"], fake, base="base")
        self.assertTrue(any("no version of this question" in p for p in self.problems(suite)), suite)
        self.assertEqual(fake.seen, [])

    def test_a_malformed_base_question_cannot_be_asked(self):
        self.write_question({**self.question, "instructions": "no placeholder"})
        subprocess.run([*self.git, "commit", "-qam", "bad base"], check=True)
        subprocess.run([*self.git, "tag", "-f", "bad", "HEAD"], check=True)
        self.write_question(self.question)
        fake = self.measure(self.good(), self.good())
        suite = ae.run_jev_suite(self.root, ["r.q"], fake, base="bad")
        self.assertTrue(any("base question has no instructions" in p for p in self.problems(suite)), suite)
        self.assertEqual(fake.seen, [])

    def test_missing_target_precision_or_bad_lane_question_fails(self):
        self.assertTrue(any("no target.precision" in p for p in self.problems(
            self.run_lane(self.measure(self.good(), self.good()), {"target": {}}))))
        for precision in (float("nan"), -0.01):
            with self.subTest(precision=precision):
                fake = self.measure(self.good(), self.good())
                suite = self.run_lane(fake, {"target": {"precision": precision}})
                self.assertEqual(suite["passed"], 0)
                self.assertEqual(fake.seen, [])
        for change in ({"instructions": "no placeholder"}, {"criteria": {"only": "one"}}, {"criteria": None},
                       {"accept": "x"}, {"state": []}):
            with self.subTest(change=change):
                fake = self.measure(self.good(), self.good())
                self.assertEqual(self.run_lane(fake, change)["passed"], 0)
                self.assertEqual(fake.seen, [])

    def test_unsupported_types_fail_active_and_are_noted_in_shadow(self):
        for mode, failed in (("active", 1), ("shadow", 0)):
            with self.subTest(mode):
                fake = self.measure(self.good(), self.good())
                suite = self.run_lane(fake, {"type": "noul", "mode": mode})
                self.assertEqual(len(suite["failures"]), failed, suite)
                self.assertEqual(fake.seen, [])

    def test_invalid_labels_fail_and_are_never_skipped(self):
        bad = {
            "unknown pattern": [{**self.labels[0], "label": ["nope"]}],
            "empty label": [{**self.labels[0], "label": []}],
            "label not a list": [{**self.labels[0], "label": "p00"}],
            "duplicate id": [self.labels[1]],
            "body missing": [{k: v for k, v in self.labels[0].items() if k != "body"}],
            "title not text": [{**self.labels[0], "title": 5}],
            "no id": [{**self.labels[0], "id": ""}],
        }
        for name, replacement in bad.items():
            with self.subTest(name):
                self.write_labels(replacement + self.labels[1:])
                fake = self.measure(self.good(), self.good())
                self.assertEqual(self.run_lane(fake)["passed"], 0)
                self.assertEqual(fake.seen, [])
        self.write_labels(self.labels[:5])
        self.assertTrue(any("only 5 held-out rows" in p for p in self.problems(self.run_lane(self.measure([], [])))))
        (self.root / "contracts/jev/derived/labels/r.q.jsonl").write_text("not json\n")
        self.assertEqual(self.run_lane(self.measure([], []))["passed"], 0)
        self.write_labels(self.labels)
        (self.root / "contracts/patterns.json").write_text("{}")  # an unreadable registry cannot vouch for labels
        self.assertTrue(any("registry" in p for p in self.problems(self.run_lane(self.measure([], [])))))

    def test_only_the_test_split_is_measured_and_control_characters_are_removed(self):
        self.write_labels([{**r, "split": "dev"} for r in self.labels[:2]] + [{**r, "body": "a\x00b\x1bc"} for r in self.labels[2:]])
        fake = self.measure(self.good()[2:], self.good()[2:])
        self.assertEqual(self.run_lane(fake)["passed"], 1)
        items = fake.seen[0][1]
        self.assertEqual(len(items), self.N - 2)
        self.assertEqual(items[0]["body"], "a b c")

    def test_a_lanes_own_labels_probe_and_results_never_replace_the_trusted_ones(self):
        lane = Path(tempfile.mkdtemp(prefix="eval-lane-"))
        shutil.rmtree(lane)
        self.addCleanup(shutil.rmtree, lane, ignore_errors=True)
        subprocess.run(["git", "clone", "-q", str(self.root), str(lane)], check=True)
        self.write_question({**self.question, "instructions": "LANE {option}"}, lane)
        self.write_labels([{**r, "label": [self.ids[0]]} for r in self.labels], root=lane)  # a convenient relabelling
        (lane / "contracts/jev/derived/probes.json").write_text(json.dumps({"probes": []}))
        lane_git = ["git", "-C", str(lane), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false"]
        subprocess.run([*lane_git, "commit", "-qam", "lane"], check=True)
        fake = self.measure(self.good(), self.good())
        suite = ae.run_jev_suite(self.root, ["r.q"], fake, base="base", target=lane, head="HEAD")
        self.assertEqual(suite["passed"], 1, suite)
        self.assertEqual([sorted(it["label"])[0] for it in fake.seen[0][1]], self.ids)  # the trusted labels, not the lane's

    def test_a_noul_set_without_a_ranked_probe_stays_unmeasurable(self):
        (self.root / "contracts/jev/derived/probes.json").write_text(json.dumps({"probes": [
            {"id": "r.q", "type": "noul-set", "labels": "labels/r.q.jsonl", "state_fields": ["title"]}]}))
        suite = self.run_lane(self.measure(self.good(), self.good()))
        self.assertEqual(suite["passed"], 0)
        self.assertIn("single yes/no", self.problems(suite)[0])

    def load_shim(self, name):
        shim_spec = importlib.util.spec_from_file_location(name, TOOLS / "agent_eval_measure.py")
        shim = importlib.util.module_from_spec(shim_spec)
        shim_spec.loader.exec_module(shim)
        sys.path.insert(0, str(TOOLS))
        try:
            import jev_ask
        finally:
            sys.path.remove(str(TOOLS))
        return shim, jev_ask

    def test_the_measure_request_carries_text_only(self):
        sent = {}

        def fake_run(argv, **kwargs):
            sent.update(json.loads(kwargs["input"]))
            Path(argv[argv.index("--out") + 1]).write_text(json.dumps({"id": "row0", "probabilities": {}}) + "\n")
            return subprocess.CompletedProcess(argv, 0, "", "")

        items = [{"id": "row0", "title": "t", "body": "b", "label": {"p00"}}]
        with mock.patch.object(ae.subprocess, "run", fake_run):
            code, rows = ae.default_measure(self.root, {"id": "r.q", "ranked": True, "question": self.question}, items)
        self.assertEqual((code, len(rows)), (0, 1))
        self.assertEqual(sent["items"], [{"id": "row0", "title": "t", "body": "b"}])  # never the label
        self.assertTrue(sent["ranked"])

    def test_active_ranked_questions_reach_the_measurement_shim(self):
        shim, jev_ask = self.load_shim("agent_eval_measure_active")
        observed = []

        def fake_child(argv, **kwargs):
            request = json.loads(kwargs["input"])
            observed.append(request["question"]["instructions"].split(":")[0])
            out = Path(argv[argv.index("--out") + 1])

            def answer(questions, state, **_):
                correct = f"r_q:{self.ids[int(state['title'][1:])]}"
                return {name: jev_ask.parse_answer({"type": "noul", "noul": 0.9 if name == correct else 0.01})
                        for name in questions}

            with mock.patch.object(jev_ask, "ask", answer):
                code = shim.ranked(jev_ask, request, out)
            return subprocess.CompletedProcess(argv, code, "", "")

        self.write_question({**self.question, "instructions": "LANE: does it involve {option}?"})
        prepared = ae.prepare_tier1(self.root, self.root, "base", "", ["r.q"])
        with mock.patch.object(ae.subprocess, "run", fake_child):
            suite = ae.run_jev_suite(self.root, ["r.q"], prepared=prepared)
        self.assertEqual((suite["passed"], suite["failures"]), (1, []))
        self.assertEqual(observed, ["BASE", "LANE"])

    def test_the_shim_exits_three_without_an_answer_and_four_for_an_invalid_question(self):
        shim, jev_ask = self.load_shim("agent_eval_measure_exit")
        request = {"question": self.question, "tag": "t", "items": [{"id": "row0", "title": "t", "body": "b"}]}
        out = self.root / "rows.jsonl"
        with mock.patch.object(jev_ask, "ask", return_value=None):
            self.assertEqual(shim.ranked(jev_ask, request, out), shim.EXIT_UNAVAILABLE)
            self.assertEqual(shim.ranked(jev_ask, {**request, "question": {**self.question, "type": "noul"}}, out),
                             shim.EXIT_INVALID)
        self.assertFalse(out.exists())

    def test_the_shim_rejects_mismatched_ranked_answers(self):
        """Fails if: a wrong-type, missing or extra model answer reaches the rank scorer."""
        shim, jev_ask = self.load_shim("agent_eval_measure_mismatch")
        request = {"question": self.question, "tag": "t", "items": [{"id": "row0", "title": "t", "body": "b"}]}
        out = self.root / "rows.jsonl"
        keys = list(jev_ask.Question(self.question).api_questions())
        noul = jev_ask.parse_answer({"type": "noul", "noul": 0.9})
        choice = jev_ask.parse_answer({"type": "choice", "choice": "true", "probabilities": {"true": 0.9}})
        valid = dict.fromkeys(keys, noul)
        for case, answers in (
            ("wrong type", {**valid, keys[0]: choice}),
            ("missing option", {key: noul for key in keys[1:]}),
            ("unrelated option", {**valid, "other:option": noul}),
        ):
            with self.subTest(case=case), mock.patch.object(jev_ask, "ask", return_value=answers):
                self.assertEqual(shim.ranked(jev_ask, request, out), shim.EXIT_INVALID)
                self.assertFalse(out.exists())

    def test_the_shim_expands_one_noul_per_option_with_the_questions_own_state(self):
        shim, jev_ask = self.load_shim("agent_eval_measure_expand")
        calls = []

        def answer(questions, state, **kwargs):
            calls.append((sorted(questions), state))
            return {name: jev_ask.Answer("noul", True, 0.9, {"true": 0.9, "false": 0.1}) for name in questions}

        question = {**self.question, "state": {"fields": ["title"], "max_chars": 3}}
        request = {"question": question, "tag": "t", "items": [{"id": "row0", "title": "abcdef", "body": "hidden"}]}
        out = self.root / "rows.jsonl"
        with mock.patch.object(jev_ask, "ask", answer):
            self.assertEqual(shim.ranked(jev_ask, request, out), 0)
        self.assertEqual(calls[0][0], sorted(f"r_q:{i}" for i in self.ids))
        self.assertEqual(calls[0][1], {"title": "abc"})  # the question's fields and max_chars, never the body
        self.assertEqual(sorted(json.loads(out.read_text())["probabilities"]), self.ids)

    def test_the_committed_context_patterns_holdout_is_valid_and_independently_provable(self):
        guard_spec = importlib.util.spec_from_file_location("pattern_guard_for_labels", TOOLS / "pattern_guard.py")
        guard = importlib.util.module_from_spec(guard_spec)
        sys.modules["pattern_guard_for_labels"] = guard
        guard_spec.loader.exec_module(guard)
        rows = ae.read_rows(REPO / "contracts/jev/derived/labels/context.patterns.jsonl")
        items, problem = ae.ranked_items([r for r in rows if r.get("split") == "test"], ae.registry_ids(REPO))
        self.assertEqual(problem, "")
        self.assertEqual(len(items), len(rows))
        data = guard.load()
        for row in rows:
            self.assertRegex(row["source"], r"^merged PR #\d+ [0-9a-f]{8}$")
            self.assertEqual(sorted(row["evidence"]), sorted(row["label"]))
            for pid, path in row["evidence"].items():
                owned = {p for p, role in guard.owners(data, path) if role in ("canonical", "owns")}
                self.assertTrue(pid in owned or path == f".agents/patterns/{pid}.md", (row["id"], pid, path))

    def test_the_real_question_is_wired_to_the_ranked_probe(self):
        question = json.loads((REPO / "contracts/jev/questions/context.patterns.json").read_text())
        self.assertEqual(ae.probe_id(REPO, question), ("context.patterns", "labels/context.patterns.jsonl"))
        prepared = ae.prepare_tier1(REPO, REPO, "HEAD", "", ["context.patterns"])
        self.assertTrue(prepared["entries"]["context.patterns"]["ranked"])
        options = list(question["criteria"])

        def fake(trusted, spec, items):
            truth = {it["id"]: it["label"] for it in items}
            return 0, [{"id": i, "probabilities": {o: 0.9 if o in truth[i] else 0.05 for o in options}} for i in truth]
        suite = ae.run_jev_suite(REPO, ["context.patterns"], fake, prepared=prepared)
        self.assertEqual((suite["cases"], suite["failures"]), (1, []))


class Tier2Tests(unittest.TestCase):
    def make_root(self, cases, config=None):
        root = Path(tempfile.mkdtemp(prefix="eval-t2-"))
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        base = root / "evals" / "agents" / "agent-behaviour"
        (base / "cases").mkdir(parents=True)
        (base / "config.json").write_text(json.dumps(config or {"max_cases": 2, "max_cost_usd": 1.0, "model": "sonnet"}))
        for case in cases:
            (base / "cases" / f"{case['id']}.json").write_text(json.dumps(case))
        return root

    def test_disabled_cases_never_call_claude(self):
        calls = []
        root = self.make_root([{"id": "a", "enabled": False, "prompt": "p", "expect": {}}])
        suite = ae.run_behaviour_suite(root, lambda *a: calls.append(a) or {})
        self.assertEqual((suite["cases"], calls), (0, []))

    def test_the_shipped_examples_are_disabled(self):
        suite = ae.run_behaviour_suite(REPO, lambda *a: self.fail("spent money"))
        files = ae.case_files(REPO / "evals" / "agents" / "agent-behaviour" / "cases")
        self.assertGreaterEqual(len(files), 3)
        self.assertEqual(suite["cases"], 0)
        for path in files:
            self.assertIs(json.loads(path.read_text())["enabled"], False)

    def test_budget_caps_cases_and_cost_and_checks_the_answer(self):
        cases = [{"id": f"c{i}", "enabled": True, "prompt": "p", "expect": {"contains": ["yes"], "not_contains": ["wait"]}}
                 for i in range(3)]
        replies = iter([{"result": "yes", "total_cost_usd": 0.6}, {"result": "I wait", "total_cost_usd": 0.6},
                        {"result": "yes", "total_cost_usd": 0.0}])
        seen = []
        suite = ae.run_behaviour_suite(self.make_root(cases), lambda p, m, t: seen.append(m) or next(replies))
        self.assertEqual((suite["cases"], suite["passed"]), (2, 1))  # max_cases 2: the third is skipped
        self.assertEqual(seen, ["sonnet", "sonnet"])
        self.assertEqual([c for c, _ in suite["failures"]], ["c1"])
        self.assertTrue(any("c2: skipped" in n for n in suite["notes"]))
        root = self.make_root(cases, {"max_cases": 5, "max_cost_usd": 0.5})
        replies = iter([{"result": "yes", "total_cost_usd": 0.6}] * 3)
        suite = ae.run_behaviour_suite(root, lambda *a: next(replies))
        self.assertEqual(suite["cases"], 1)  # the cost cap stops further cases

    def test_tier_two_runs_trusted_cases_only(self):
        root = self.make_root([{"id": "a", "enabled": True, "prompt": "trusted prompt", "expect": {}}])
        lane = self.make_root([{"id": "a", "enabled": True, "prompt": "trusted prompt", "expect": {}},
                               {"id": "evil", "enabled": True, "prompt": "LANE PROMPT", "expect": {}}])
        prompts = []
        suite = ae.run_behaviour_suite(root, lambda p, m, t: prompts.append(p) or {"result": "ok", "total_cost_usd": 0.0}, lane)
        self.assertEqual(prompts, ["trusted prompt"])
        self.assertEqual(suite["cases"], 1)
        self.assertIn("evil: lane case not run: tier 2 runs trusted cases only", suite["notes"])
        # through evaluate(), and a lane-only case never sees claude even when the trusted set is empty
        suites = ae.evaluate(self.make_root([]), tier=2, target=lane, claude=lambda *a: self.fail("ran a lane case"))
        self.assertEqual(suites[0]["cases"], 0)
        self.assertTrue(any("lane case not run" in n for n in suites[0]["notes"]))

    def test_the_default_claude_call_has_no_tools_and_a_temp_cwd(self):
        seen = {}

        def fake_run(cmd, **kw):
            seen.update(cmd=cmd, cwd=kw["cwd"])
            return subprocess.CompletedProcess(cmd, 0, stdout='{"result": "x", "total_cost_usd": 0.1}', stderr="")
        with mock.patch.object(ae.subprocess, "run", fake_run):
            self.assertEqual(ae.default_claude("p", "sonnet", 5)["result"], "x")
        self.assertEqual(seen["cmd"][seen["cmd"].index("--tools") + 1], "")
        self.assertNotEqual(Path(seen["cwd"]).resolve(), REPO)


class LanderHookTests(unittest.TestCase):
    def load_lander(self):
        spec2 = importlib.util.spec_from_file_location("lane_land_for_eval", TOOLS / "lane_land.py")
        ll = importlib.util.module_from_spec(spec2)
        sys.modules["lane_land_for_eval"] = ll
        spec2.loader.exec_module(ll)
        self.addCleanup(sys.modules.pop, "lane_land_for_eval", None)
        return ll

    def stub_trees(self, tmp):
        lane, base = Path(tmp) / "lane", Path(tmp) / "base"
        for tree in (lane, base):
            (tree / "tools").mkdir(parents=True)
            (tree / "tools" / "agent_eval.py").write_text(
                "import os, sys\nprint('base=' + os.environ.get('FENTON_EVAL_BASE', '-'))\n"
                "print('argv=' + ' '.join(sys.argv[1:]))\nprint('\\nRan 1 tests in 0.001s\\n\\nOK')\n")
        return lane, base

    def test_the_lander_runs_the_trusted_harness_against_the_lane_and_gives_only_that_run_the_eval_base(self):
        ll = self.load_lander()
        with tempfile.TemporaryDirectory() as tmp:
            lane, base = self.stub_trees(tmp)
            seen = []
            real = ll._run_fixed

            def spy(tree, command, timeout, extra_env=None):
                code, out = real(tree, command, timeout, extra_env)
                if "agent_eval" in command:
                    seen.append((tree.name, command, out))
                return code, out
            with mock.patch.object(ll, "_run_fixed", spy):
                ll.run_tests(lane, "true", base_clone=base, base_key="k", base_counts={}, eval_base="refs/remotes/origin/main")
        (base_tree, base_command, base_out), (lane_tree, lane_command, lane_out) = seen
        self.assertEqual((base_tree, base_command), ("base", "python3 tools/agent_eval.py"))
        self.assertIn("base=-", base_out)
        self.assertEqual(lane_tree, "base")  # the lane's evaluation runs from the TRUSTED checkout...
        self.assertIn(str(base / "tools" / "agent_eval.py"), lane_command)
        self.assertIn(f"--target {lane}", lane_command)  # ...with the lane as the thing under test
        self.assertIn("base=refs/remotes/origin/main", lane_out)

    def test_the_eval_stage_comes_first_and_runs_in_a_freshly_reset_clone(self):
        ll = self.load_lander()
        with tempfile.TemporaryDirectory() as tmp:
            lane, base = self.stub_trees(tmp)
            env = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t"}
            run = lambda *a: subprocess.run(["git", "-C", str(lane), *a], check=True, capture_output=True,
                                            env={**os.environ, **env})
            run("init", "-q")
            run("add", "-A")
            run("commit", "-qm", "lane")
            committed = run("rev-parse", "HEAD").stdout.decode().strip()
            (lane / "tools" / "agent_eval.py").write_text("tampered after the commit\n")  # a modified tracked file
            (lane / "junk.txt").write_text("untracked\n")
            (lane / "ignored.pyc").write_text("x")
            order = []
            real = ll._run_fixed

            heads = []

            def spy(tree, command, timeout, extra_env=None):
                if "agent_eval" in command and tree.name == "base" and "--target" in command:
                    heads.append((extra_env or {}).get("FENTON_EVAL_HEAD"))
                    order.append(("eval", (lane / "junk.txt").exists(), (lane / "tools" / "agent_eval.py").read_text()[:6]))
                elif command == "true":
                    order.append(("tests",))
                return real(tree, command, timeout, extra_env)
            with mock.patch.object(ll, "_run_fixed", spy):
                ll.run_tests(lane, "true", base_clone=base, base_key="k", base_counts={})
        # the trusted base's tests run first (before any lane code); then the lane's eval, clean; the lane's own tests last
        self.assertEqual(order, [("tests",), ("eval", False, "import"), ("tests",)])
        self.assertEqual(heads, [committed])  # the eval stage is given the SHA it was reset to

    def test_an_unclean_clone_is_refused_for_the_eval_stage(self):
        ll = self.load_lander()
        with tempfile.TemporaryDirectory() as tmp:
            lane, _ = self.stub_trees(tmp)
            with self.assertRaises(ll.Refused):
                ll.fresh_checkout(lane)  # not a git checkout at all: no commit to reset to


if __name__ == "__main__":
    unittest.main()
