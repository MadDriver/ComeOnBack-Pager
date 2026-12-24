#!/bin/bash
# Usage: capture.sh <device type> <size label>. Run in an app checkout that has Screens/.
# Leaves <label>-ipad-<screen>-<size>-<theme>.png in out/.
set -euo pipefail
read -r _ label < Screens/app-ref
size=$2
shots=/tmp/pager-screens
rm -rf "$shots"; mkdir -p "$shots" out

runtime=$(xcrun simctl list runtimes -j | jq -r '[.runtimes[] | select(.platform == "iOS" and .isAvailable)] | sort_by(.version | split(".") | map(tonumber)) | last.identifier')
udid=$(xcrun simctl create "screens-$size" "$1" "$runtime")
echo "$1 on $runtime"
xcrun simctl bootstatus "$udid" -b

# The test names a screen by writing <screen>-<theme>.request once it is showing.
while true; do
  for request in "$shots"/*.request; do
    [ -e "$request" ] || continue
    name=$(basename "$request" .request)
    picture="out/$label-ipad-${name%-*}-$size-${name##*-}.png"
    xcrun simctl io "$udid" screenshot "$picture"
    sips -r 270 "$picture" >/dev/null # the simulator saves landscape sideways
    rm "$request"; touch "$shots/$name.done"
  done
  sleep 0.2
done &
trap "kill $! || true" EXIT

xcodegen generate --spec screens.yml
xcode() {
  xcodebuild -project "ComeOnBack Pager.xcodeproj" -scheme PagerScreens -derivedDataPath build \
    -destination "id=$udid" -parallel-testing-enabled NO -configuration Debug CODE_SIGNING_ALLOWED=NO "$@"
}
xcode build-for-testing
xcode test-without-building -only-testing:PagerRotate
xcode test-without-building -only-testing:PagerScreens
