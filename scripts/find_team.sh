#!/usr/bin/env bash
# Prints the Apple team IDs of the signing certificates in your keychain.
# A free Personal Team shows up here after you add your Apple ID in Xcode > Settings > Accounts
# and build to a device once.
set -euo pipefail
found=0
while IFS= read -r subject; do
  team="$(printf '%s' "$subject" | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')"
  name="$(printf '%s' "$subject" | sed -nE 's/.*CN ?= ?([^,\/]+).*/\1/p')"
  if [ -n "$team" ]; then
    echo "$team   $name"
    found=1
  fi
done < <(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject 2>/dev/null"; close("openssl x509 -noout -subject 2>/dev/null")}')
if [ "$found" = 0 ]; then
  echo "No Apple Development certificate found. In Xcode: Settings > Accounts > add your Apple ID," >&2
  echo "then select your team once under the OpenStrain target > Signing & Capabilities." >&2
  exit 1
fi
