#!/bin/bash
# Fails if a built app still has the hooks that UI tests use (UITestLaunch.swift).
#   scripts/check-release.sh "<path>/ComeOnBack Pager.app"
set -euo pipefail

app="${1:?usage: check-release.sh <app bundle>}"

# Every release build has this address, so finding it shows that the search works.
if ! grep -rqaF 'https://atcpager.com' "$app"; then
  echo "error: no release address in '$app'. Is it a release build?" >&2
  exit 1
fi
if grep -rlaF 'COB_UITEST_' "$app"; then
  echo "error: '$app' has the UI test hooks." >&2
  exit 1
fi
echo "No UI test hooks in '$app'."
