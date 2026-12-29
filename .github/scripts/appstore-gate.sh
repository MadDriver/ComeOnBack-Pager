#!/usr/bin/env bash
# Names the one build of a version that may go to App Store Review, and refuses unless the commit
# it was made from passed ./check (release-gate.sh) and release.yml uploaded it. That commit is the one
# tagged v<version>. Apple takes a build number once per version, so if release.yml uploaded it,
# nobody else's build has the same one.
#   appstore-gate.sh [<version>] [<build>]
#     version  default: the MARKETING_VERSION of this checkout
#     build    only accepted if it is the tagged commit's own; without one fastlane would take the
#              newest on TestFlight, which can come from anywhere
# Sets the step outputs version and build. Needs a checkout with all tags.
# Env: GITHUB_REPOSITORY, GH_TOKEN (statuses and actions: read).
set -euo pipefail

fail() {
  echo "::error::Not submitting: $1"
  exit 1
}

# setting <commit> <name>: its value in project.yml, which must be the same for every target
setting() {
  git show "$1:project.yml" | sed -nE "s/^ *$2: *\"?([0-9.]+)\"? *\$/\1/p" | sort -u
}

version=${1:-$(setting HEAD MARKETING_VERSION)}
[[ $version =~ ^[0-9]+(\.[0-9]+)*$ ]] || fail "'${version}' is not one version."
sha=$(git rev-parse -q --verify "refs/tags/v${version}^{commit}") \
  || fail "there is no tag v${version}. Release it to TestFlight first, or run this again with the version to submit."
build=$(setting "$sha" CURRENT_PROJECT_VERSION)
[[ $build =~ ^[0-9]+$ ]] || fail "could not read one build number from project.yml at v${version}."
[ -z "${2:-}" ] || [ "$2" = "$build" ] || fail "build $2 is not the one made from v${version}, which is ${build}."

"$(dirname "$0")/release-gate.sh" "$sha"

run=$(gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/release.yml/runs?head_sha=${sha}&event=push&per_page=100" \
  --jq "[.workflow_runs[] | select(.head_branch == \"v${version}\")]
    | max_by(.run_number) // empty | \"\(.id) \(.conclusion // .status) \(.html_url)\"") \
  || fail "could not read the release.yml runs of v${version} from the GitHub API."
[ -n "$run" ] || fail "release.yml never ran for the tag v${version}, so build ${build} did not come from it."
read -r run_id run_result run_url <<<"$run"
[ "$run_result" = success ] || fail "the release.yml run of v${version} is ${run_result}, not success. See ${run_url}."
# Without its secrets release.yml is green too, but uploads nothing.
uploaded=$(gh api "repos/${GITHUB_REPOSITORY}/actions/runs/${run_id}/jobs?per_page=100" \
  --jq 'any(.jobs[].steps[]?; .name == "Build + upload to TestFlight" and .conclusion == "success")') \
  || fail "could not read the jobs of ${run_url}."
[ "$uploaded" = true ] || fail "the release.yml run of v${version} uploaded nothing. See ${run_url}."
echo "OK: release.yml uploaded build ${build} of v${version} (${run_url})"
printf 'version=%s\nbuild=%s\n' "$version" "$build" | tee -a "$GITHUB_OUTPUT"
