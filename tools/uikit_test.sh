#!/usr/bin/env bash
# Sequential hosted UIKit tests. The caller owns the simulator through devcap; never shut it down between runs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UDID="${1:?usage: uikit_test.sh UDID [runs] [xcodebuild test arguments...]}"
RUNS="${2:-1}"
shift 2 2>/dev/null || shift
[[ "$RUNS" =~ ^[1-9][0-9]*$ ]] || { echo "invalid run count: $RUNS" >&2; exit 2; }
DD="${FENTON_DERIVED_DATA:-$ROOT/apple/build/dd-uitest}"
cd "$ROOT/apple"
xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$UDID" -b
for ((run=1; run<=RUNS; run++)); do
  # The preceding xcodebuild may have left an app process exiting. Wait for our own app, not for a global simulator shutdown.
  xcrun simctl terminate "$UDID" com.sfenton.home >/dev/null 2>&1 || true
  # `bootstatus` alone is not proof that launchd_sim is answering Mach IPC after a previous hosted process.
  for ((attempt=1; attempt<=10; attempt++)); do
    if xcrun simctl spawn "$UDID" launchctl list >/dev/null 2>&1; then break; fi
    if ((attempt == 10)); then echo "simulator launchd did not answer for $UDID" >&2; exit 65; fi
    sleep 1
  done
  if [[ -n "${UIKIT_TEST_LOG_PREFIX:-}" ]]; then
    mkdir -p "$(dirname "$UIKIT_TEST_LOG_PREFIX")"
    xcodebuild test -project FentonHome.xcodeproj -scheme FentonHome -configuration Debug \
      -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -skipPackagePluginValidation \
      -parallel-testing-enabled NO "$@" > "$UIKIT_TEST_LOG_PREFIX-$run.log" 2>&1
    tail -8 "$UIKIT_TEST_LOG_PREFIX-$run.log"
  else
    xcodebuild test -project FentonHome.xcodeproj -scheme FentonHome -configuration Debug \
      -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -skipPackagePluginValidation \
      -parallel-testing-enabled NO "$@"
  fi
done
