#!/usr/bin/env bash
# Records the start or the result of a complete ./check on its commit on GitHub, as the status
# laptop/check that release-gate.sh asks for. Only ./check calls it.
#   record-check.sh <owner/repo> <full-sha> <pending|success|failure> <description>
# Exit code 1 if nothing was recorded; the last line says why.
set -euo pipefail

repo=$1 sha=$2 state=$3 description=$4

not_recorded() {
  echo "NOT RECORDED on GitHub: $1"
  exit 1
}

command -v gh >/dev/null || not_recorded "gh is not installed."
known=$(gh api "repos/$repo/commits/$sha" --jq .sha 2>/dev/null) && [ "$known" = "$sha" ] \
  || not_recorded "it doesn't know this commit, or doesn't answer. Push the commit and run ./check again."
by=$(gh api -X POST "repos/$repo/statuses/$sha" --jq .creator.login \
  -f state="$state" -f context=laptop/check -f description="${description:0:140}") \
  || not_recorded "it refused (see above)."
[ "$by" = lunoho ] || not_recorded "it was set by $by, and a release only accepts lunoho's."
echo "recorded on GitHub: laptop/check $state"
