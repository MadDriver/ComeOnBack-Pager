#!/usr/bin/env bash
# Saves a job's second run on main when its pull request already passed it on identical code.
#   ci-once.sh <name> [<path>...]
#     name  what the job checks, unique in the repo
#     path  dependency files: if one changed, main runs the job anyway, because only main can save
#           the caches that every pull request reads
# On a pull request it sets the step outputs proof and proof_file. The job's last step uploads that
# file as an artifact of that name, so a proof exists only if every step before it succeeded.
# On a push to main it looks for that proof. If it is there, it sets code=false, which skips the
# job's steps like ci-scope.sh does (run it after that one, in the same step: the last value
# counts), and covered_by=<the run that tested it>.
# Whatever is unclear runs the tests, so this never fails a job. Needs a checkout with
# fetch-depth: 2, for the merge's parents, and GH_TOKEN (actions: read).
set -euo pipefail

run_everything() {
  echo "Running $name: $1."
  exit 0
}

name=$1
shift
proof="tested-$name-$(git rev-parse 'HEAD^{tree}')"

if [ "$GITHUB_EVENT_NAME" = pull_request ]; then
  # Our own runner keeps its files between jobs, so what passes there is tested again on main.
  [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ] || run_everything "no proof from a runner of our own"
  echo "$name of $GITHUB_REPOSITORY passed in run $GITHUB_RUN_ID" >"$RUNNER_TEMP/$proof.txt"
  printf 'proof=%s\nproof_file=%s\n' "$proof" "$RUNNER_TEMP/$proof.txt" | tee -a "$GITHUB_OUTPUT"
  exit 0
fi

[ "$GITHUB_EVENT_NAME" = push ] || run_everything "started by $GITHUB_EVENT_NAME"
[ "$GITHUB_REF" = refs/heads/main ] || run_everything "$GITHUB_REF is not main"
# "Re-run all jobs" is how to get a full run of a commit whose tests were skipped.
[ "$GITHUB_RUN_ATTEMPT" = 1 ] || run_everything "started again by hand"

read -r _ _ tested_commit more <<<"$(git rev-list --parents -n 1 HEAD)"
[ -n "$tested_commit" ] && [ -z "$more" ] || run_everything "not a merge of one branch"
[ $# = 0 ] || git diff --quiet HEAD^1 HEAD -- "$@" || run_everything "its caches must be saved anew"

# The tree in the name says the code is identical. The commit says the proof is from the merged
# pull request, and the repository that no fork wrote it.
export proof tested_commit
run_id=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$proof&per_page=100" --jq '
  [.artifacts[]
   | select(.name == env.proof and .expired == false)
   | .workflow_run
   | select(.head_sha == env.tested_commit)
   | select(.head_repository_id == (env.GITHUB_REPOSITORY_ID | tonumber))
   | .id] | max // empty') || run_everything "could not ask GitHub for a proof"
[[ $run_id =~ ^[0-9]+$ ]] || run_everything "no proof $proof from $tested_commit"

echo "Skipping $name: the pull request passed it on identical code."
{
  echo "code=false"
  echo "covered_by=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$run_id"
} | tee -a "$GITHUB_OUTPUT"
