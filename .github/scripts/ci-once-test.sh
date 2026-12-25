#!/usr/bin/env bash
# Tests ci-once.sh, and release-gate.sh where the repo has one, with made-up answers from GitHub.
# Needs only git and jq.
set -euo pipefail

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/bin" "$work/repo"

# Answers with $GH_ANSWER, or with $GH_JOBS for a run's jobs, filtered by the caller's own --jq.
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$2" >>"$GH_LOG"
[ -z "${GH_FAILS:-}" ] || { echo "HTTP 502" >&2; exit 1; }
answer=$GH_ANSWER
case $2 in */jobs*) answer=$GH_JOBS ;; esac
jq -r "$4" <<<"$answer"
GH
cat >"$work/bin/docker" <<'DOCKER'
#!/usr/bin/env bash
[ -z "${NO_IMAGE:-}" ]
DOCKER
chmod +x "$work/bin/gh" "$work/bin/docker"
export PATH="$work/bin:$PATH" GH_LOG="$work/gh.log" GH_ANSWER='{}' GH_JOBS='{}'
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GITHUB_REPOSITORY=o/r GITHUB_REPOSITORY_ID=7 GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=99
export RUNNER_TEMP="$work"

cd "$work/repo"
git init -q -b main .
commit() { echo "$1" >"$1" && git add "$1" && git commit -qm "$1"; }
commit base
git switch -qc topic && commit topic
git switch -q main && git switch -qc other && commit other
git switch -q main && git merge -q --no-ff -m merge topic
merge=$(git rev-parse HEAD)
tested=$(git rev-parse topic)
tree=$(git rev-parse 'HEAD^{tree}')

passed=0
failed=0
result() {
  if [ "$2" = "$3" ]; then
    passed=$((passed + 1))
    echo "ok    $1"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s\n  expected: %s\n  got:      %s\n%s\n' "$1" "$2" "$3" "$(cat "$work/log")"
  fi
}

# once <test> <expected outputs, joined by spaces> [VAR=value...]: a push of HEAD to main.
# $dependencies are the script's other arguments.
dependencies=()
once() {
  local test=$1 expected=$2
  shift 2
  : >"$work/out"
  local status=0
  env GITHUB_EVENT_NAME=push GITHUB_REF=refs/heads/main GITHUB_RUN_ATTEMPT=1 \
    RUNNER_ENVIRONMENT=github-hosted GITHUB_OUTPUT="$work/out" "$@" \
    "$BASH" "$scripts/ci-once.sh" unit ${dependencies[@]+"${dependencies[@]}"} >"$work/log" 2>&1 || status=$?
  result "$test" "${expected:+$expected }exit=0" "$(tr '\n' ' ' <"$work/out")exit=$status"
}

# artifact <name> <commit> <repository id> <expired>
artifact() {
  jq -n --arg name "$1" --arg sha "$2" --argjson repo "$3" --argjson expired "$4" \
    '{artifacts: [{name: $name, expired: $expired,
      workflow_run: {id: 42, head_sha: $sha, repository_id: 7, head_repository_id: $repo}}]}'
}

skip="code=false covered_by=https://github.com/o/r/actions/runs/42"
good=$(artifact "tested-unit-$tree" "$tested" 7 false)

echo "# On main"
once "skips what the pull request passed" "$skip" GH_ANSWER="$good"
result "asks for this job's name and tree" \
  "repos/o/r/actions/artifacts?name=tested-unit-$tree&per_page=100" "$(tail -1 "$GH_LOG")"
once "takes the newest of several proofs" "$skip" \
  GH_ANSWER="$(jq '.artifacts += [.artifacts[0] | .workflow_run.id = 41]' <<<"$good")"
once "runs without a proof" "" GH_ANSWER='{"artifacts": []}'
once "runs if the proof is of other code" "" GH_ANSWER="$(artifact "tested-unit-$(git rev-parse 'topic~^{tree}')" "$tested" 7 false)"
once "runs if the proof is of another job" "" GH_ANSWER="$(artifact "tested-lint-$tree" "$tested" 7 false)"
once "runs if the proof expired" "" GH_ANSWER="$(artifact "tested-unit-$tree" "$tested" 7 true)"
once "runs if the proof is of another commit" "" GH_ANSWER="$(artifact "tested-unit-$tree" "$(git rev-parse other)" 7 false)"
once "runs if the proof is of the merge's first parent" "" GH_ANSWER="$(artifact "tested-unit-$tree" "$(git rev-parse HEAD^1)" 7 false)"
once "runs if the proof is from a fork" "" GH_ANSWER="$(artifact "tested-unit-$tree" "$tested" 8 false)"
once "runs if the fork is gone" "" GH_ANSWER="$(artifact "tested-unit-$tree" "$tested" null false)"
once "runs if GitHub fails" "" GH_ANSWER="$good" GH_FAILS=1
once "runs if the answer is no JSON" "" GH_ANSWER='<html>'
once "runs if the answer has no list" "" GH_ANSWER='{"message": "Not Found"}'
once "runs on release/**" "" GH_ANSWER="$good" GITHUB_REF=refs/heads/release/1.0
once "runs on a tag" "" GH_ANSWER="$good" GITHUB_REF=refs/tags/v1.0.0
once "runs if started by hand" "" GH_ANSWER="$good" GITHUB_EVENT_NAME=workflow_dispatch
once "runs if started again by hand" "" GH_ANSWER="$good" GITHUB_RUN_ATTEMPT=2

dependencies=('top*' other.txt)
once "runs if a dependency file changed" "" GH_ANSWER="$good"
dependencies=(base other.txt)
once "skips if other files changed" "$skip" GH_ANSWER="$good"
dependencies=()

echo "# Commits that are no merge of one branch, with a proof that would fit"
git checkout -q topic
once "runs on a direct push" "" GH_ANSWER="$good"
git checkout -q --detach "$merge~1" && git merge -q --squash topic >/dev/null && git commit -qm squash
once "runs on a squash with the tested tree" "" GH_ANSWER="$good"
git checkout -q --detach "$merge~1" && git merge -q --no-ff -m octopus topic other >/dev/null
once "runs on a merge of two branches" "" \
  GH_ANSWER="$(artifact "tested-unit-$(git rev-parse 'HEAD^{tree}')" "$tested" 7 false)"
git checkout -q --detach other && git merge -q --no-ff -m moved topic >/dev/null
once "runs if main had moved on" "" GH_ANSWER="$good"
git clone -q --depth 1 "file://$work/repo" "$work/shallow" -b main
cd "$work/shallow"
once "runs if the checkout has no parents" "" GH_ANSWER="$good"
cd "$work/repo"

echo "# On a pull request"
git checkout -q main
: >"$GH_LOG"
once "names a proof and skips nothing" "proof=tested-unit-$tree proof_file=$work/tested-unit-$tree.txt" \
  GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/1/merge GH_ANSWER="$good"
result "the proof's file exists" yes "$([ -s "$work/tested-unit-$tree.txt" ] && echo yes)"
result "asks GitHub nothing" "" "$(cat "$GH_LOG")"
once "gives no proof on a runner of our own" "" \
  GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/1/merge RUNNER_ENVIRONMENT=self-hosted

if [ -f "$scripts/release-gate.sh" ]; then
  echo "# The release check"
  # gate <test> <expected exit code> <text its output must have> [VAR=value...]
  gate() {
    local test=$1 expected=$2 text=$3
    shift 3
    local status=0
    env IMAGE=image BUILD_WORKFLOW=build.yml REQUIRED_JOBS="test boot" "$@" \
      "$BASH" "$scripts/release-gate.sh" "$merge" >"$work/log" 2>&1 || status=$?
    result "$test" "$expected yes" "$status $(grep -qF -- "$text" "$work/log" && echo yes)"
  }
  runs='{"workflow_runs": [{"id": 5, "run_number": 1, "html_url": "https://run/5"}]}'
  jobs='{"jobs": [
    {"name": "test", "conclusion": "success", "steps": [
      {"name": "Covered by https://run/4", "conclusion": "success"}, {"name": "Tests", "conclusion": "skipped"}]},
    {"name": "boot", "conclusion": "success", "steps": [
      {"name": "Covered by ", "conclusion": "skipped"}, {"name": "Boot", "conclusion": "success"}]}]}'
  gate "accepts green jobs" 0 "OK: $merge" GH_ANSWER="$runs" GH_JOBS="$jobs"
  gate "says which job a pull request covered" 0 "test: success (Covered by https://run/4)" GH_ANSWER="$runs" GH_JOBS="$jobs"
  gate "says which job ran" 0 "boot: success (ran on this commit)" GH_ANSWER="$runs" GH_JOBS="$jobs"
  gate "refuses a failed job" 1 "boot=failure" GH_ANSWER="$runs" \
    GH_JOBS="$(jq '.jobs[1].conclusion = "failure"' <<<"$jobs")"
  gate "refuses a skipped job" 1 "test=skipped" GH_ANSWER="$runs" \
    GH_JOBS="$(jq '.jobs[0] |= (.conclusion = "skipped" | .steps = [])' <<<"$jobs")"
  gate "refuses a job still running" 1 "test=in_progress" GH_ANSWER="$runs" \
    GH_JOBS="$(jq '.jobs[0] |= (.conclusion = null | .status = "in_progress")' <<<"$jobs")"
  gate "refuses a missing job" 1 "boot=missing" GH_ANSWER="$runs" GH_JOBS="$(jq 'del(.jobs[1])' <<<"$jobs")"
  gate "refuses a commit without a run" 1 "no build.yml push run" GH_ANSWER='{"workflow_runs": []}'
  gate "refuses if GitHub fails" 1 "could not read" GH_FAILS=1
  gate "refuses without an image" 1 "could not find image" GH_ANSWER="$runs" GH_JOBS="$jobs" NO_IMAGE=1
fi

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
