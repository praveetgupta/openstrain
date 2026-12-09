# Shared helpers for the scripts in this folder. Source it; do not run it.
# Works with the bash 3.2 that ships with macOS.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROJECT="$REPO_ROOT/OpenStrain.xcodeproj"

# Build products must NOT live under ~/Desktop, ~/Documents or ~/Downloads. On this Mac a
# Simulator test runner that loads a package test bundle from ~/Desktop blocks in open() and
# xcodebuild hangs forever (those folders are privacy-protected and iCloud-synced). So derived
# data goes under ~/Library, one folder per checkout (lanes and device-test worktrees never
# share build products).
_checkout_id="$(printf %s "$REPO_ROOT" | shasum | cut -c1-8)"
if [ -z "${OPENSTRAIN_DERIVED_DATA:-}" ]; then
  OPENSTRAIN_DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/OpenStrain-ci-$_checkout_id"
fi
CI_OUT="$OPENSTRAIN_DERIVED_DATA/ci"

say() { printf '\n== %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

require_tool() {
  command -v "$1" >/dev/null 2>&1 || die "$1 is not installed. Run scripts/bootstrap.sh"
}

# Prints the UDID of the Simulator to test on, creating it on first use.
#
# Each checkout gets its own Simulator device ("OpenStrain CI <checkout id>"). Two agents testing
# at the same time would otherwise install the same bundle ID on one device and break each
# other's runs.
# Override with OPENSTRAIN_SIM_UDID=<udid>. OPENSTRAIN_SIM_TYPE="iPhone 17" picks the device type
# used when the Simulator is created.
pick_simulator() {
  if [ -n "${OPENSTRAIN_SIM_UDID:-}" ]; then
    echo "$OPENSTRAIN_SIM_UDID"
    return
  fi
  local name="OpenStrain CI $_checkout_id" udid runtime type
  udid="$(xcrun simctl list devices available | grep -F "$name (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')"
  if [ -n "$udid" ]; then
    echo "$udid"
    return
  fi
  runtime="$(xcrun simctl list runtimes | grep -E '^iOS ' | grep -v -i unavailable | tail -1 | awk '{print $NF}')"
  [ -n "$runtime" ] || die "no iOS Simulator runtime is installed. Xcode > Settings > Components > add an iOS Simulator runtime"
  for type in "${OPENSTRAIN_SIM_TYPE:-}" "iPhone 17 Pro" "iPhone 17" "iPhone 16 Pro" "iPhone 16"; do
    [ -n "$type" ] || continue
    if udid="$(xcrun simctl create "$name" "$type" "$runtime" 2>/dev/null)"; then
      echo "$udid"
      return
    fi
  done
  die "could not create a Simulator for runtime $runtime"
}

# xcodebuild with the flags every invocation needs.
#   -IDEBuildLocationStyle=Unique  ignore a custom/shared build location set in Xcode's settings,
#                                  so products always land inside -derivedDataPath.
xcb() {
  xcodebuild -project "$PROJECT" -derivedDataPath "$OPENSTRAIN_DERIVED_DATA" \
    -IDEBuildLocationStyle=Unique "$@"
}

# Runs a command, logging to a file. On failure prints the errors and the log path.
run_logged() {
  local log="$1"
  shift
  if "$@" >"$log" 2>&1; then
    return 0
  fi
  echo "--- failed: errors from $log"
  grep -E "error:|✘|failed|Testing cancelled|\*\* (TEST|BUILD) FAILED" "$log" | grep -v "^ *export " | sort -u | head -60
  echo "--- full log: $log"
  return 1
}
