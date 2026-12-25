#!/usr/bin/env bash
# Refuses to release a commit unless its own CI passed: the newest run of ci.yml on exactly that
# commit, after a push or started by hand. A green job there either ran or was covered, because
# ci-once.sh skips one only if the merged pull request passed it on identical code.
#   ci-gate.sh <full-sha>
# Env: GITHUB_REPOSITORY, GH_TOKEN (actions: read), REQUIRED_JOBS (space-separated job names).
# Read-only, so it can be run by hand against any commit.
set -euo pipefail

sha=$1

fail() {
  echo "::error::Not releasing ${sha}: $1"
  exit 1
}

# Not the runs of pull requests: they test a merge commit, not the commit they are listed under.
run=$(gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/ci.yml/runs?head_sha=${sha}&per_page=100" \
  --jq '[.workflow_runs[] | select(.event == "push" or .event == "workflow_dispatch")]
    | max_by(.run_number) // empty | "\(.id) \(.html_url)"') \
  || fail "could not read its CI runs from the GitHub API."
[ -n "$run" ] || fail "no CI run. Push the commit to main, or run 'gh workflow run ci.yml --ref <branch that ends in it>', let CI finish, then re-run this job."
read -r run_id run_url <<<"$run"

jobs=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}/jobs?per_page=100" \
  --jq '.jobs[] | "\(.name)\t\(.conclusion // .status)"') \
  || fail "could not read the jobs of ${run_url}."

bad=""
for job in $REQUIRED_JOBS; do
  result=$(awk -F'\t' -v job="$job" '$1 == job { print $2 }' <<<"$jobs")
  echo "${job}: ${result:-missing}"
  [ "$result" = success ] || bad+=" ${job}=${result:-missing}"
done
[ -z "$bad" ] || fail "required CI jobs did not succeed:${bad}. See ${run_url}; re-run this job once they are green."

echo "OK: ${sha} passed ${REQUIRED_JOBS} (${run_url})"
