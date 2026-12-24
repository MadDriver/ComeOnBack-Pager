sec() { local n=$1 s=$(date +%s); shift; "$@" > last.log 2>&1 || { echo "FAILED $n"; grep -E "error:|Failing" last.log | cut -c1-600 | head -20; tail -5 last.log; }; echo "RESULT $(( $(date +%s) - s ))s $n"; }
x() { xcodebuild -project "ComeOnBack Pager.xcodeproj" -scheme ComeOnBackPager -derivedDataPath dd -configuration Debug CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO "$@"; }
ipad() { xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("iOS-18")) | .value[] | select(.name | startswith("iPad"))][0].udid'; }
suite() {
  local n=$1 d=$2 r=$3; shift 3
  echo "RESULT start $(date +%T) $n"
  sec "$n" x -destination "id=$d" -resultBundlePath "$r.xcresult" -collect-test-diagnostics never "$@" test-without-building
  grep -E "Test Suite 'All tests'|Executed .* tests|Test Case.*Board.*(passed|failed)|LAB" last.log | grep -v "Test Suite '[^A]" | cut -c1-900 || true
}
sample() { while true; do echo "SAMPLE $(date +%T)"; ps -Ao %cpu,comm -r | sed 1d | head -7 | sed 's#/.*/##'; sleep 5; done; }
hogs() { echo "HOGS"; ps -Ao time,comm | sort -t: -k1,1nr -k2,2nr | head -30 | sed 's#/.*/##'; }
