#!/usr/bin/env bash
# One-time (and after every pull): install the build tools and generate OpenStrain.xcodeproj.
# Usage: scripts/bootstrap.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
cd "$REPO_ROOT"

xcodebuild -version >/dev/null 2>&1 || die "Xcode is not installed or not selected. Install Xcode, then: sudo xcode-select -s /Applications/Xcode.app"

for tool in xcodegen swiftlint; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    command -v brew >/dev/null 2>&1 || die "$tool is missing and Homebrew is not installed. Install Homebrew from https://brew.sh, then run this again"
    say "Installing $tool"
    brew install "$tool"
  fi
done

say "Generating OpenStrain.xcodeproj"
xcodegen generate --quiet --spec project.yml

if [ ! -f Config/Local.xcconfig ]; then
  echo "note: no Config/Local.xcconfig yet. Simulator builds work. For your iPhone run: scripts/set_team.sh"
fi
echo "Ready. Open OpenStrain.xcodeproj, or run scripts/ci.sh"
