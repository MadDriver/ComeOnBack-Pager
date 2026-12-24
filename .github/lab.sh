sec() { local n=$1 s=$(date +%s); shift; "$@" > last.log 2>&1 || { echo "FAILED $n"; grep -E "error:|Failing" last.log | cut -c1-600 | head -20; tail -5 last.log; }; echo "RESULT $(( $(date +%s) - s ))s $n"; }
x() { xcodebuild -project "ComeOnBack Pager.xcodeproj" -scheme ComeOnBackPager -derivedDataPath dd -configuration Debug CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO "$@"; }
ipad() { xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("iOS-18")) | .value[] | select(.name | startswith("iPad"))][0].udid'; }
suite() {
  local n=$1 d=$2 r=$3; shift 3
  START=$(date "+%Y-%m-%d %H:%M:%S"); echo "RESULT start $START $n"
  sec "$n" x -destination "id=$d" -resultBundlePath "$r.xcresult" -collect-test-diagnostics never "$@" test-without-building
  grep -E "Test Suite 'All tests'|Executed .* tests" last.log | tail -3 || true
}
timeline() {
  xcrun xcresulttool export diagnostics --path "$2.xcresult" --output-path "diag-$2" > /dev/null || true
  find "diag-$2" -type f | head -20
  find "diag-$2" -type f -name "*.log" -size -2000k | while read -r f; do echo "FILE $f"; grep -vE "Test Case|LAB" "$f" | cut -c1-260 | head -70; done || true
  echo "DEVICE LOG"
  xcrun simctl spawn "$1" log show --start "$START" --style compact --predicate 'eventMessage CONTAINS "co.amalgamated.ComeOnBackPager" OR process == "testmanagerd" OR process == "installcoordinationd"' 2>/dev/null | cut -c1-230 | head -90 || true
}
sample() { while true; do echo "SAMPLE $(date +%T) $(sysctl -n vm.loadavg vm.swapusage | paste -sd' ' -) $(iostat -c 2 -w 1 disk0 | tail -1)"; ps -Ao %cpu,comm -r | sed 1d | head -9 | sed 's#/.*/##' | paste -sd';' -; sleep 3; done; }
