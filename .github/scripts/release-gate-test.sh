#!/usr/bin/env bash
# Tests release-gate.sh with made-up answers from GitHub. Needs only jq.
set -euo pipefail

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/bin"
sha=$(printf 'a%.0s' $(seq 40))
other=$(printf 'b%.0s' $(seq 40))
export passed_sha=$sha
# Knows the statuses of $passed_sha only, filtered by the caller's own --jq.
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
[ -z "${GH_FAILS:-}" ] || { echo "HTTP 502" >&2; exit 1; }
answer='[]'
case $2 in "repos/o/r/commits/$passed_sha/statuses?per_page=100") answer=$GH_ANSWER ;; esac
jq -r "$4" <<<"$answer"
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r

passed=0
failed=0
# gate <test> <expected exit code> <text its output must have> [VAR=value...]
gate() {
  local test=$1 expected=$2 text=$3 status=0
  shift 3
  env "$@" "$BASH" "$scripts/release-gate.sh" "${commit:-$sha}" >"$work/log" 2>&1 || status=$?
  if [ "$status" = "$expected" ] && grep -qF -- "$text" "$work/log"; then
    passed=$((passed + 1))
    echo "ok    $test"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s (exit %s)\n%s\n' "$test" "$status" "$(cat "$work/log")"
  fi
}
# status <id> <state> [<account>] [<context>]
status() {
  jq -nc --argjson id "$1" --arg state "$2" --arg by "${3:-lunoho}" --arg context "${4:-laptop/check}" \
    '{id: $id, state: $state, context: $context, description: "9 passed", creator: {login: $by}}'
}
all() { local IFS=,; echo "[$*]"; }
green=$(status 5 success)

gate "accepts a commit that passed" 0 "OK: $sha passed ./check (9 passed)" GH_ANSWER="$(all "$green")"
gate "refuses a commit without a status" 1 "./check has not passed on it" GH_ANSWER='[]'
commit=$other gate "refuses if only another commit passed" 1 "./check has not passed on it" GH_ANSWER="$(all "$green")"
gate "refuses a failure" 1 "./check says failure" GH_ANSWER="$(all "$(status 5 failure)")"
gate "refuses an unfinished one" 1 "./check says pending" GH_ANSWER="$(all "$(status 5 pending)")"
gate "refuses a success that a newer failure replaced" 1 "./check says failure" \
  GH_ANSWER="$(all "$(status 6 failure)" "$green")"
gate "accepts a failure that a newer success replaced" 0 "OK: $sha" \
  GH_ANSWER="$(all "$green" "$(status 4 failure)")"
gate "goes by age, not by the order of the answer" 1 "./check says failure" \
  GH_ANSWER="$(all "$green" "$(status 6 failure)")"
gate "refuses the status of another account" 1 "from somebody, not from lunoho" \
  GH_ANSWER="$(all "$(status 5 success somebody)")"
gate "refuses the status of a workflow" 1 "from github-actions[bot], not from lunoho" \
  GH_ANSWER="$(all "$(status 6 success 'github-actions[bot]')" "$green")"
gate "refuses another check's success" 1 "./check has not passed on it" \
  GH_ANSWER="$(all "$(status 5 success lunoho other/check)")"
gate "refuses if GitHub doesn't answer" 1 "could not read its statuses" GH_FAILS=1
gate "refuses an answer that is no list" 1 "could not read its statuses" GH_ANSWER='{"message": "Not Found"}'
gate "refuses an empty answer" 1 "./check has not passed on it" GH_ANSWER=''
commit=v1.2.3 gate "refuses what is no commit id" 1 "no full commit id" GH_ANSWER="$(all "$green")"

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
