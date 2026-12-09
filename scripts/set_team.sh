#!/usr/bin/env bash
# Writes your Apple team ID to Config/Local.xcconfig (git-ignored) and regenerates the project.
# Usage: scripts/set_team.sh [TEAM_ID]      (without an argument it uses the only team it finds)
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
cd "$REPO_ROOT"

TEAM="${1:-}"
if [ -z "$TEAM" ]; then
  teams="$(scripts/find_team.sh | awk '{print $1}' | sort -u)"
  [ "$(printf '%s\n' "$teams" | wc -l | tr -d ' ')" = 1 ] || die "several teams found; pass one: scripts/set_team.sh <TEAM_ID>
$(scripts/find_team.sh)"
  TEAM="$teams"
fi
printf '%s' "$TEAM" | grep -Eq '^[A-Z0-9]{10}$' || die "'$TEAM' is not a 10-character team ID"

FILE=Config/Local.xcconfig
if [ -f "$FILE" ] && grep -q '^DEVELOPMENT_TEAM' "$FILE"; then
  sed -i '' -E "s/^DEVELOPMENT_TEAM.*/DEVELOPMENT_TEAM = $TEAM/" "$FILE"
else
  printf '// Local signing overrides. Git-ignored. See docs/SIGNING.md.\nDEVELOPMENT_TEAM = %s\n' "$TEAM" >> "$FILE"
fi
xcodegen generate --quiet --spec project.yml
echo "Team set in $FILE. The project was regenerated."
