#!/usr/bin/env bash
# Tests `check` with made-up Xcode tools that only note what they were asked to do, and a made-up
# GitHub.
# Needs git and jq.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/repo/.github/scripts" "$work/bin"
cat >"$work/bin/xcodebuild" <<'XCODEBUILD'
#!/usr/bin/env bash
[ -z "${NO_XCODE:-}" ] || exit 1
if [ "$1" = -version ]; then printf 'Xcode 1.2\nBuild version 1A2\n'; exit; fi
(IFS='|'; echo "xcodebuild|$*|") >>"$LOG"
case " $* " in *" ${FAILS:-nothing} "*) exit 65 ;; esac
XCODEBUILD
cat >"$work/bin/xcrun" <<'XCRUN'
#!/usr/bin/env bash
case "$*" in
  "simctl list runtimes -j") echo "$RUNTIMES" ;;
  "simctl create "*) echo "xcrun $*" >>"$LOG"; echo NEW-UDID ;;
  "simctl boot "*) echo "xcrun $*" >>"$LOG"; [ -z "${NO_START:-}" ] ;;
  "simctl bootstatus "* | "simctl shutdown "*) echo "xcrun $*" >>"$LOG" ;;
  "simctl spawn NEW-UDID launchctl list") printf '1\t0\tother\n77\t0\tcom.apple.telephonyutilities.callservicesd\n' ;;
  "simctl delete "*) echo "xcrun $*" >>"$LOG" ;;
  *show-sdk-path) [ -z "${NO_SDK:-}" ] ;;
  "xcresulttool get test-results summary "*)
    echo "{\"totalTestCount\": ${TESTS:-7}, \"passedTests\": ${TESTS:-7}, \"failedTests\": 0, \"skippedTests\": 0}" ;;
  *) echo "unexpected: xcrun $*" >&2; exit 1 ;;
esac
XCRUN
cat >"$work/bin/pmset" <<'PMSET'
#!/usr/bin/env bash
echo asked >>"$ASKED"
[ "$(wc -l <"$ASKED")" -lt 3 ] || echo "  Created for PID: 77. "
PMSET
cat >"$work/bin/xcodegen" <<'XCODEGEN'
#!/usr/bin/env bash
if [ "$1" = --version ]; then echo "Version: 3.4"; else echo "xcodegen $*" >>"$LOG"; fi
XCODEGEN
cat >"$work/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$*" in
  *"-X POST"*) printf '%s\n' "$@" >"$SENT"; echo lunoho ;;
  *) git rev-parse HEAD ;;
esac
GH
echo 'echo "script tests ran"' >"$work/repo/.github/scripts/some-test.sh"
chmod +x "$work/bin/"* "$work/repo/.github/scripts/some-test.sh"
cp "$root/check" "$work/repo/"
cp "$root/.github/scripts/record-check.sh" "$work/repo/.github/scripts/"
cd "$work/repo"
git init -q
git add .
git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm test
type=com.apple.CoreSimulator.SimDeviceType
runtime=com.apple.CoreSimulator.SimRuntime
RUNTIMES=$(jq -n --arg t "$type" --arg r "$runtime" '
  def runtime($v; $models): {identifier: "\($r).iOS-\($v | gsub("[.]"; "-"))", version: $v, isAvailable: true,
    supportedDeviceTypes: [$models[] | {identifier: "\($t).\(.)", productFamily: .[:4]}]};
  {runtimes: [runtime("18.10"; ["iPhone-16", "iPad-mini", "iPad-Pro-11-inch-M4-8GB"]),
    runtime("18.5"; ["iPad-old"]), runtime("26.0"; ["iPad-new"])]}')
export RUNTIMES LOG="$work/log" SENT="$work/sent" ASKED="$work/asked" SIMULATOR_SETTLES=0 PATH="$work/bin:/usr/bin:/bin"
passed=0
failed=0
result() {
  if [ "$2" = "$3" ]; then
    passed=$((passed + 1))
    echo "ok    $1"
  else
    failed=$((failed + 1))
    printf 'FAIL  %s\n  expected: %s\n  got:      %s\n%s\n' "$1" "$2" "$3" "$(cat "$work/out")"
  fi
}

# try <test> <expected exit code> <text its output must have> <arguments> [VAR=value...]
try() {
  local test=$1 expected=$2 text=$3 args=$4
  shift 4
  local status=0
  : >"$LOG"
  rm -f "$SENT"
  # shellcheck disable=SC2086 # several arguments
  env "$@" ./check $args >"$work/out" 2>&1 || status=$?
  tr -s ' ' <"$work/out" >"$work/squeezed"
  result "$test" "$expected yes" "$status $([[ $(<"$work/squeezed") == *"$text"* ]] && echo yes)"
}
# asked <test> <text a call must have>
asked() { result "$1" yes "$(grep -qF -- "$2" "$LOG" && echo yes)"; }

# recorded <test> <state, or nothing>
recorded() { result "$1" "$2" "$(sed -n 's/^state=//p' "$SENT" 2>/dev/null | grep . || echo nothing)"; }

try "runs both jobs" 0 "PASSED after" ""
recorded "records that they passed" success
result "with the number of tests" 1 "$(grep -c '^description=test, release-build in .* s\. 7 unit tests: 7 passed' "$SENT")"
result "and without this computer's name" 0 "$(grep -c "$(hostname -s)" "$SENT" || true)"
asked "tests on a new iPad with the newest iOS 18" "$type.iPad-Pro-11-inch-M4-8GB $runtime.iOS-18-10"
asked "and on no other" "|-destination|platform=iOS Simulator,id=NEW-UDID|"
result "that was started once before" "boot bootstatus shutdown xcodebuild" \
  "$(sed -nE 's/^xcrun simctl (boot|bootstatus|shutdown) NEW-UDID$/\1/p; s/^(xcodebuild)\|.*platform=iOS Simulator.*/\1/p' "$LOG" | paste -sd' ' -)"
result "until its phone service opened the sound output" 3 "$(wc -l <"$ASKED" | tr -d ' ')"
asked "deletes it afterwards" "xcrun simctl delete NEW-UDID"
asked "builds the release for a device" "|generic/platform=iOS|-configuration|Release|build|"
result "counts the tests" 1 "$(grep -c '^7 unit tests: 7 passed' <(sed -n '/== Result/,$p' "$work/out"))"
try "runs only the job asked for" 0 "release-build generate ok" release-build RUNTIMES='{"runtimes": []}'
recorded "records nothing then" nothing
result "and not the other" 0 "$(grep -c simctl "$LOG" || true)"

try "fails if the tests fail" 1 "test unit-tests FAILED" "" FAILS=test
recorded "records that they failed" failure
asked "still deletes the iPad" "xcrun simctl delete NEW-UDID"
result "skips the rest of that job" yes "$(tr -s ' ' <"$work/out" | grep -q 'test test-count not run' && echo yes)"
result "but runs the other one" yes "$(tr -s ' ' <"$work/out" | grep -q 'release-build release-build ok' && echo yes)"
try "fails if no test ran" 1 "test test-count FAILED" test TESTS=0
echo 'exit 1' >.github/scripts/some-test.sh
try "fails if a script test fails" 1 "test scripts FAILED" test
git checkout -q .github

try "a fast check compiles" 0 "fast compile ok" fast
result "and starts no simulator" 0 "$(grep -c simctl "$LOG" || true)"
recorded "and records nothing" nothing
try "runs the tests also if that start fails" 0 "did not see" test NO_START=1

try "stops without Xcode" 2 "Xcode. Choose one" "" NO_XCODE=1
result "before it runs anything" 0 "$(wc -l <"$LOG" | tr -d ' ')"
try "stops without iOS 18" 2 "An iOS 18 simulator runtime" test RUNTIMES='{"runtimes": []}'
try "stops without the iOS SDK" 2 "Xcode's iOS SDK" release-build NO_SDK=1
try "refuses an unknown job" 2 "usage" nonsense
try "refuses an unknown step" 2 "usage" "--step nonsense"
echo x >>.github/scripts/some-test.sh
try "says that the folder has other code than the commit" 1 "with uncommitted changes" ""
recorded "and records nothing" nothing
rm "$work/bin/xcodegen"
try "stops without XcodeGen" 2 "xcodegen" ""

echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
