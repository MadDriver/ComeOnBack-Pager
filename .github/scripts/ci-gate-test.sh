#!/usr/bin/env bash
# Tests ci-gate.sh with made-up answers from GitHub. Needs only jq.
set -euo pipefail

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/bin"
# Answers with $GH_ANSWER, or with $GH_JOBS for a run's jobs, filtered by the caller's own --jq.
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
echo "$2" >>"$GH_LOG"
[ -z "${GH_FAILS:-}" ] || exit 1
answer=$GH_ANSWER
case $2 in */jobs*) answer=$GH_JOBS ;; esac
jq -r "$4" <<<"$answer"
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" GH_LOG="$work/gh.log" GH_ANSWER='{}' GH_JOBS='{}' GITHUB_REPOSITORY=o/r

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

# gate <test> <expected exit code> <text its output must have> [VAR=value...]
gate() {
  local test=$1 expected=$2 text=$3
  shift 3
  local status=0
  env REQUIRED_JOBS="test build" "$@" "$BASH" "$scripts/ci-gate.sh" abc >"$work/log" 2>&1 || status=$?
  result "$test" "$expected yes" "$status $(grep -qF -- "$text" "$work/log" && echo yes)"
}
runs='{"workflow_runs": [
  {"id": 5, "run_number": 1, "event": "push", "html_url": "https://run/5"},
  {"id": 6, "run_number": 2, "event": "push", "html_url": "https://run/6"},
  {"id": 7, "run_number": 3, "event": "pull_request", "html_url": "https://run/7"}]}'
jobs='{"jobs": [{"name": "test", "conclusion": "success"}, {"name": "build", "conclusion": "success"}]}'
: >"$GH_LOG"
gate "accepts a green run" 0 "OK: abc" GH_ANSWER="$runs" GH_JOBS="$jobs"
result "asks for this commit's runs, then for the jobs of the newest that is no pull request's" \
  "repos/o/r/actions/workflows/ci.yml/runs?head_sha=abc&per_page=100 repos/o/r/actions/runs/6/jobs?per_page=100" \
  "$(paste -sd' ' "$GH_LOG")"
gate "accepts a green run started by hand" 0 "https://run/6" GH_JOBS="$jobs" \
  GH_ANSWER="$(jq '.workflow_runs[1].event = "workflow_dispatch"' <<<"$runs")"
gate "refuses without a run" 1 "no CI run" GH_ANSWER='{"workflow_runs": []}'
gate "refuses with a pull request's run only" 1 "no CI run" GH_JOBS="$jobs" \
  GH_ANSWER="$(jq '.workflow_runs |= .[2:]' <<<"$runs")"
gate "refuses a failed job" 1 "build=failure" GH_ANSWER="$runs" \
  GH_JOBS="$(jq '.jobs[1].conclusion = "failure"' <<<"$jobs")"
gate "refuses a job still running" 1 "test=in_progress" GH_ANSWER="$runs" \
  GH_JOBS="$(jq '.jobs[0] |= (.conclusion = null | .status = "in_progress")' <<<"$jobs")"
gate "refuses a missing job" 1 "build=missing" GH_ANSWER="$runs" GH_JOBS="$(jq 'del(.jobs[1])' <<<"$jobs")"
gate "refuses if GitHub fails" 1 "could not read" GH_FAILS=1

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
