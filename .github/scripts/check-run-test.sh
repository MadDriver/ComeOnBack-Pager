#!/usr/bin/env bash
# Tests the part of `check` that is the same in every repo: which runs are recorded on GitHub, and
# that the caller's folder stays as it is. The steps and GitHub are made up. Needs git.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
mkdir -p "$work/bin" "$work/repo/.github/scripts"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"-X POST"*)
    [ -z "${REFUSED:-}" ] || { echo "HTTP 502" >&2; exit 1; }
    printf '%s\n' "$@" | sed -n 's/^state=//p' >>"$SENT"
    echo lunoho
    ;;
  *) [ -n "${UNKNOWN:-}" ] || git rev-parse HEAD ;;
esac
GH
cat >"$work/repo/check" <<'HEAD'
#!/usr/bin/env bash
set -euo pipefail
steps() { echo one two; }
step() {
  if [ "$1" = cleanup ]; then return; fi
  echo "$1 in $PWD" >>"$RAN"
  echo "9 passed" >>"$GITHUB_STEP_SUMMARY"
  case ${HAPPENS:-} in
    failure) return 1 ;;
    interruption) kill -TERM "$PPID" ;;
  esac
}
tools() { :; }
versions() { echo "no tools"; }
jobs_with_containers=" "
repo=r
github=o/r
all_jobs="a b"
flags=""
reports=""
HEAD
sed -n '/^#--- the rest is the same/,$p' "$root/check" >>"$work/repo/check"
cp "$root/.github/scripts/record-check.sh" "$work/repo/.github/scripts/"
chmod +x "$work/bin/gh" "$work/repo/check"
export PATH="$work/bin:$PATH" SENT="$work/sent" RAN="$work/ran"
cd "$work/repo"
git init -q -b main .
git add .
git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm test

passed=0
failed=0
# run <test> <exit code> <text its output must have> <states it records> <steps it runs> <arguments> [VAR=value...]
run() {
  local test=$1 expected=$2 text=$3 states=$4 count=$5 args=$6 status=0
  shift 6
  : >"$SENT"
  : >"$RAN"
  # shellcheck disable=SC2086 # several arguments
  env "$@" ./check $args >"$work/log" 2>&1 || status=$?
  if [ "$status" = "$expected" ] && grep -qF -- "$text" "$work/log" \
    && [ "$(paste -sd' ' "$SENT")" = "$states" ] && [ "$(grep -c . "$RAN")" = "$count" ] \
    && [ "$(git symbolic-ref -q HEAD)" = refs/heads/main ]; then
    passed=$((passed + 1))
    echo "ok    $test"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s (exit %s, recorded "%s", now on %s)\n%s\n%s\n' "$test" "$status" "$(paste -sd' ' "$SENT")" \
      "$(git symbolic-ref -q HEAD || echo "no branch")" "$(cat "$RAN")" "$(cat "$work/log")"
  fi
}
run "records a start and a pass" 0 "PASSED after" "pending success" 4 ""
run "records a start and a failure" 1 "FAILED after" "pending failure" 2 "" HAPPENS=failure
run "leaves only the start if it is interrupted" 143 "" "pending" 1 "" HAPPENS=interruption
run "runs nothing if the start can't be recorded" 2 "nothing ran" "" 0 "" REFUSED=1
run "runs nothing on a commit that GitHub doesn't know" 2 "Push the commit" "" 0 "" UNKNOWN=1
run "records nothing for one job" 0 "NOT RECORDED" "" 2 a REFUSED=1
run "records nothing for the fast check" 0 "NOT RECORDED" "" 2 fast REFUSED=1
# As in a git hook.
run "works in a copy, whatever git's variables say" 0 "PASSED after" "pending success" 4 "" \
  GIT_DIR="$PWD/.git" GIT_WORK_TREE="$PWD" GIT_INDEX_FILE="$PWD/.git/index"
if grep -q "in $PWD\$" "$RAN"; then
  echo "FAIL  ran in the caller's folder"
  failed=$((failed + 1))
fi
echo x >>.github/scripts/record-check.sh
run "records nothing with uncommitted changes" 0 "NOT RECORDED" "" 4 ""

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
