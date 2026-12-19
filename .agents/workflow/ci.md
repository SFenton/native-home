# CI

> **What:** what each workflow guards and the rules every workflow follows. **Read when:** a check fails or hangs, or you touch a workflow.

## Workflows

| Workflow | Runs on | Guards |
|---|---|---|
| `pr-checks.yml` | Every pull request and every push to `main`; hosted runners | Repository checks, tool tests, the house-data scan, the app build, Smoke on iPhone, Duo and iPad, the journeys, hosted unit-test classes (iPhone) and Swift suites the diff reaches, and the coverage floor on the changed files. Its aggregate job `pr-checks` is the required check. |
| `ios-release.yml` | Every push to `main`; hosted runners | Tags the next version, builds, signs and uploads it ([versioning](versioning.md)). It runs no tests and does not wait for `pr-checks`. |
| `nightly.yml` | Daily and dispatch; hosted runners | The Gate journeys, one runner per family and shard, and the full coverage floor on one runner. |
| `release-health.yml` | Daily | One issue per silent release failure class. |
| `runtimes.yml` | Weekly | Smoke on the older supported iOS runtimes; advisory. |

Job names, runner labels, repository variables and schedules live in the workflow files under `.github/workflows/`.

## Merge gate

- `pr-checks` is the only required check on `main`, and PRs squash merge with zero required reviews or sign-offs.
- `pr-checks` verifies that the pull request author is the repository owner's personal GitHub account (by immutable numeric account and repository IDs — no username or email) and that the head branch belongs to this repository.
- On pull requests, checks are scoped to changed code and affected tests; a skipped job passes the aggregate only when its scope allows the skip (`tools/ci_aggregate.py`).

## Rules for workflows

- Pull-request jobs run on hosted runners only. Self-hosted runners run only trusted events: dispatch, a tag, a push to `main`.
- A hosted job uses plain `pull_request`, never `pull_request_target`; actions are pinned by commit SHA; top-level permissions are read-only and a job widens them only when it must. `tools/tests/test_hosted_workflows.py` lints these rules.
- Every job on a hosted Mac image carries the one repository-variable switch the same test checks.
- A tool-test failure already present on the pull request's base does not fail the pull request; only a new failure does (`tools/ci_new_failures.py`).
- Red tool tests on `main` file or update one workflow issue (job `report-red-main`); the next green run on `main` closes it (job `close-red-main`).
- A pull request that touches the Core or Design packages runs every Swift suite; any other app pull request runs the suites its diff reaches.
- A run on `main` is never cancelled by a newer run; a pull request's newer run cancels its older one.
- The nightly caps its journeys matrix so one of the account's five macOS slots stays free for pull requests.
- Every self-hosted job starts with the disk preflight of `tools/ci_hygiene.py`, and every compile or simulator run there takes a `tools/devcap.py` capacity hold.

## Nightly failures

- `tools/nightly_report.py` keeps one issue per failing area and comments on it while it keeps failing.
- An infra result files and closes nothing: a machine problem is not a code fix.
- Only a passing full run closes a nightly issue. Leave a nightly issue open after merging a fix so the next green run closes it.
