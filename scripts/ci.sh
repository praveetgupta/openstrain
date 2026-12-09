#!/usr/bin/env bash
# The whole check that must pass before every PR: generate, lint, build, test.
#
# Usage: scripts/ci.sh [--skip-ui] [--skip-lint] [--unit-only]
#   --skip-ui     skip the XCUITest scheme (faster inner loop; run the full thing before a PR)
#   --skip-lint   skip SwiftLint
# Environment: OPENSTRAIN_PROBE_UITEST=1 also runs the HealthKit permission-sheet UI test,
#              OPENSTRAIN_SIM_UDID chooses the Simulator (default: one per checkout, created on first use),
#              OPENSTRAIN_DERIVED_DATA moves the build folder (keep it out of ~/Desktop).
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
cd "$REPO_ROOT"

SKIP_UI=0
SKIP_LINT=0
for arg in "$@"; do
  case "$arg" in
    --skip-ui|--unit-only) SKIP_UI=1 ;;
    --skip-lint) SKIP_LINT=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) die "unknown option $arg" ;;
  esac
done

require_tool xcodegen
START=$(date +%s)
mkdir -p "$CI_OUT"

say "Generate project"
xcodegen generate --quiet --spec project.yml

if [ "$SKIP_LINT" = 0 ]; then
  require_tool swiftlint
  say "SwiftLint"
  swiftlint lint --strict --quiet
fi

# Bundled data that is generated from source files (lane B's tools). Each check fails when the
# committed output is stale or a mapping rule breaks. Standard-library Python, about a second.
say "Generated data"
for tools in Packages/ExerciseLibrary/Tools Packages/DesignSystem/BodyMap/Tools Packages/Scoring/Tools; do
  [ -d "$tools" ] || continue
  for generator in "$tools"/convert_*.py "$tools"/generate_*.py; do
    [ -f "$generator" ] || continue
    /usr/bin/python3 "$generator" --check | tail -1
  done
  if ls "$tools"/test_*.py >/dev/null 2>&1; then
    /usr/bin/python3 -m unittest discover -s "$tools" -p 'test_*.py' 2>&1 | tail -3
  fi
done

UDID="$(pick_simulator)"
# Boot it and wait: UI tests fail with "Timed out waiting for AX loaded notification" on a
# Simulator that is still starting.
xcrun simctl bootstatus "$UDID" -b >/dev/null
say "Unit tests (app + packages) on Simulator $UDID"
rm -rf "$CI_OUT/Unit.xcresult"
run_logged "$CI_OUT/unit.log" xcb test -scheme OpenStrain \
  -destination "platform=iOS Simulator,id=$UDID" -resultBundlePath "$CI_OUT/Unit.xcresult"
grep -E "Test run with|Executed [1-9][0-9]* tests" "$CI_OUT/unit.log" | sed 's/^[^A-Za-z]*//' || true

# The watch companion is not part of the iPhone app, so it gets its own build. Compile only: this
# needs the watchOS SDK that ships with Xcode, not a watchOS Simulator runtime.
if ls "$REPO_ROOT"/WatchApp/*.swift >/dev/null 2>&1; then
  say "Watch app build (watchOS Simulator SDK)"
  run_logged "$CI_OUT/watch.log" xcb build -scheme OpenStrainWatch -destination "generic/platform=watchOS Simulator"
fi

if [ "$SKIP_UI" = 0 ]; then
  say "UI tests on Simulator $UDID"
  # Variables prefixed TEST_RUNNER_ are passed to the UI test process without the prefix.
  export TEST_RUNNER_OPENSTRAIN_PROBE_UITEST="${OPENSTRAIN_PROBE_UITEST:-0}"
  ui_tests() {
    rm -rf "$CI_OUT/UI.xcresult"
    run_logged "$CI_OUT/ui.log" xcb test -scheme OpenStrainUITests \
      -destination "platform=iOS Simulator,id=$UDID" -resultBundlePath "$CI_OUT/UI.xcresult"
  }
  # UI tests can flake on a busy Mac: retry once (spec §14.3).
  ui_tests || { say "UI tests failed; retrying once"; ui_tests; }
  grep -E "Executed [0-9]+ tests?" "$CI_OUT/ui.log" | tail -1 | sed 's/^[^A-Za-z]*//' || true
fi

say "CI passed in $(( $(date +%s) - START ))s (logs and result bundles: $CI_OUT)"
