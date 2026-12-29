#!/usr/bin/env bash
# Refuses to release a commit unless `./check` passed on exactly that commit.
#   release-gate.sh <full-sha>
# ./check records its result on the commit as the status laptop/check. The newest one counts, and
# only if lunoho set it: no other account and no workflow can stand in for it.
# A hotfix on an older tag: push it on any branch and run ./check.
# Env: GITHUB_REPOSITORY, GH_TOKEN (statuses: read).
# Read-only, so it can be run by hand against any commit. Whatever is unclear refuses.
set -euo pipefail

sha=$1

fail() {
  echo "::error::Not releasing ${sha}: $1"
  exit 1
}

[[ $sha =~ ^[0-9a-f]{40}$ ]] || fail "that is no full commit id."

# Newest first. The status of another commit can't be in this answer.
status=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${sha}/statuses?per_page=100" \
  --jq '[.[] | select(.context == "laptop/check")] | max_by(.id) // empty
    | "\(.state) \(.creator.login) \(.description)"') \
  || fail "could not read its statuses from the GitHub API."
[ -n "$status" ] || fail "./check has not passed on it. Run ./check on this commit, then re-run this job."
read -r state by description <<<"$status"
[ "$by" = lunoho ] || fail "its newest laptop/check status is from ${by}, not from lunoho."
[ "$state" = success ] || fail "./check says ${state}: ${description}. Once it passes on this commit, re-run this job."

echo "OK: ${sha} passed ./check (${description})"
