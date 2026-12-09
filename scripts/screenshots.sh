#!/usr/bin/env bash
# Exports the screenshots that the UI tests attached to their last run (scripts/ci.sh).
# Usage: scripts/screenshots.sh <output-dir> [max-pixel-height]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

OUT="${1:-}"
[ -n "$OUT" ] || die "usage: scripts/screenshots.sh <output-dir> [max-pixel-height]"
MAX="${2:-1400}"
RESULT="$CI_OUT/UI.xcresult"
[ -d "$RESULT" ] || die "no UI test result at $RESULT. Run scripts/ci.sh first"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
xcrun xcresulttool export attachments --path "$RESULT" --output-path "$TMP" >/dev/null
mkdir -p "$OUT"
# manifest.json maps exported file names to the attachment names set in the tests.
/usr/bin/python3 - "$TMP" "$OUT" <<'PY'
import json, os, re, shutil, sys
src, out = sys.argv[1], sys.argv[2]
manifest = json.load(open(os.path.join(src, "manifest.json")))
for test in manifest:
    for att in test.get("attachments", []):
        name = att.get("suggestedHumanReadableName") or att["exportedFileName"]
        # "01-today_0_<uuid>.png" -> "01-today.png"
        base = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(\.\w+)$", r"\1", name)
        if base.lower().endswith(".png"):
            shutil.copyfile(os.path.join(src, att["exportedFileName"]), os.path.join(out, base))
            print(os.path.join(out, base))
PY
for f in "$OUT"/*.png; do
  sips -Z "$MAX" "$f" >/dev/null
done
