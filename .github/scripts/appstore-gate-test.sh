#!/usr/bin/env bash
# Tests appstore-gate.sh in a made-up repo, with made-up answers from GitHub. Needs git and jq.
set -euo pipefail

scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir "$work/bin" "$work/repo"
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# release <result> <tag>: the runs of release.yml
release() {
  echo '{"workflow_runs": [{"id": 9, "run_number": 1, "event": "push", "head_branch": "'"$2"'", "conclusion": "'"$1"'", "html_url": "https://run/9"}]}'
}
case $2 in
  */runs/9/jobs*) answer='{"jobs": [{"name": "release", "steps": [{"name": "Build + upload to TestFlight", "conclusion": "'${UPLOAD:-success}'"}]}]}' ;;
  "repos/o/r/commits/$TAGGED/statuses?per_page=100")
    answer='[{"id": 1, "state": "'$RUN'", "context": "laptop/check", "description": "9 passed", "creator": {"login": "lunoho"}}]' ;;
  */commits/*) answer='[]' ;;
  */release.yml/*"$TAGGED"*"&event=push"*) answer=$(release "${RELEASE:-success}" "${RELEASE_TAG:-v1.0}") ;;
  *) answer='{"workflow_runs": []}' ;;
esac
jq -r "$4" <<<"$answer"
GH
chmod +x "$work/bin/gh"
export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_OUTPUT="$work/out"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

cd "$work/repo"
git init -q -b main .
# release <version> <build of the app> <build of the widget>
release() {
  printf '  A:\n    MARKETING_VERSION: "%s"\n    CURRENT_PROJECT_VERSION: %s\n  B:\n    MARKETING_VERSION: "%s"\n    CURRENT_PROJECT_VERSION: %s\n' \
    "$1" "$2" "$1" "$3" >project.yml
  git add . && git -c commit.gpgsign=false commit -qm "$1"
}
release 1.0 7 7 && git -c tag.gpgsign=false tag -a -m 1.0 v1.0
TAGGED=$(git rev-parse HEAD)
export TAGGED
release 1.1 8 9 && git -c tag.gpgsign=false tag v1.1
release 1.2 10 10

passed=0
failed=0
# gate <test> <expected exit code> <text its output must have> <result of ./check> [argument...]
gate() {
  local test=$1 expected=$2 text=$3 run=$4 status=0
  shift 4
  : >"$GITHUB_OUTPUT"
  RUN=$run "$BASH" "$scripts/appstore-gate.sh" "$@" >"$work/log" 2>&1 || status=$?
  if [ "$status" = "$expected" ] && grep -qF -- "$text" "$work/log" \
    && { [ "$status" = 0 ] || [ ! -s "$GITHUB_OUTPUT" ]; }; then
    passed=$((passed + 1))
    echo "ok    $test"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s (exit %s)\n%s\n' "$test" "$status" "$(cat "$work/log")"
  fi
}
gate "names the tagged build" 0 "build=7" success 1.0
gate "accepts the tagged build" 0 "build=7" success 1.0 7
gate "refuses another build" 1 "build 9 is not the one made from v1.0, which is 7" success 1.0 9
gate "refuses a version without a tag" 1 "there is no tag v1.2" success
gate "refuses a tag that failed ./check" 1 "./check says failure" failure 1.0
gate "refuses a tag with two build numbers" 1 "Not submitting: could not read one build number" success 1.1
RELEASE=failure gate "refuses if the upload failed" 1 "release.yml run of v1.0 is failure" success 1.0
RELEASE_TAG=v9 gate "refuses if release.yml ran for another tag only" 1 "never ran for the tag v1.0" success 1.0
UPLOAD=skipped gate "refuses if release.yml uploaded nothing" 1 "uploaded nothing" success 1.0
gate "refuses what is no version" 1 "is not one version" success '1.0 build:9'
git checkout -q v1.0
gate "takes the version of the checkout" 0 "version=1.0" success

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
