#!/bin/bash
# TEMPORARY, not for main: breaks the app on purpose, one fault at a time, and expects the
# test for it to fail. Run by ui-tests.yml on this branch only.
set -uo pipefail
missed=0
app="ComeOnBack Pager"

build_and_test() { # scheme, test
  local common=(-project "$app.xcodeproj" -scheme "$1" -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build)
  xcodebuild "${common[@]}" COMPILER_INDEX_STORE_ENABLE=NO $SIGN_LOCALLY -quiet build-for-testing > build.log 2>&1 \
    || { grep error: build.log; echo "::error::the fault does not compile"; return 2; }
  xcodebuild "${common[@]}" -only-testing:"$2" test-without-building > test.log 2>&1
}

plant() { # name, scheme, test, file, old text, new text
  local start=$SECONDS
  echo "::group::$1"
  FILE="$4" OLD="$5" NEW="$6" python3 -c '
import os
path, old, new = (os.environ[k] for k in ("FILE", "OLD", "NEW"))
text = open(path).read()
assert text.count(old) == 1, f"{text.count(old)} matches in {path}"
open(path, "w").write(text.replace(old, new))' || { missed=1; return; }
  build_and_test "$2" "$3"; local result=$?
  grep -E "error: |Test Case.*(passed|failed)" test.log | sort -u | cut -c1-400
  git checkout -q -- "$4"
  echo "::endgroup::"
  if [ $result -eq 65 ] || { [ $result -eq 1 ] && grep -q "Test Case.*failed" test.log; }; then
    echo "RED as it should be: $1 ($((SECONDS - start)) s)"
  else
    echo "::error::NOT CAUGHT ($result): $1"; missed=1
  fi
}

ui=ComeOnBackPagerUITests flows=ComeOnBackPagerUITests/ConsoleFlowTests

plant "18: the position is not sent" $ui $flows/testPagingChangingAndCancelling \
  "$app/Data/Network/APIClient.swift" \
  'var body: [String: Any] = ["time": time]
        if let forPosition { body["forPosition"] = forPosition }
        _ = try await send(path: "controllers/\(pathSafe(initials))/beback"' \
  'let body: [String: Any] = ["time": time]
        _ = try await send(path: "controllers/\(pathSafe(initials))/beback"'

plant "19: the app sends although the board is old" $ui $flows/testPagingFromAnOldBoardSendsNothing \
  "$app/Data/PagingViewModel.swift" 'inDoubt || outdatedBoardDate != nil ||' 'inDoubt ||'

plant "20: after a lost answer the app sends again by itself" $ui $flows/testALostAnswerToAPageThatArrivedPagesOnce \
  "$app/Data/PagingViewModel.swift" '            boardIsBehind()
            logger.error("\(action.failureTitle)' '            try? await send(action)
            boardIsBehind()
            logger.error("\(action.failureTitle)'

plant "20: Retry does nothing" $ui $flows/testAPageThatGotLostCanBeSentAgain \
  "$app/Views/ActionBanners.swift" 'Task { await pagingVM.retry(failure) }' '_ = failure'

plant "20: Retry is offered over someone else's page" $ui $flows/testALostPageIsNotRepeatedOverSomeoneElses \
  "$app/Data/PagingViewModel.swift" 'func advice(for failure: ActionFailure) -> FailureAdvice {' \
  'func advice(for failure: ActionFailure) -> FailureAdvice {
        if true { return .retry }'

plant "the stand-in names a field wrongly" ComeOnBackPager ComeOnBackPagerTests/StubAnswersTests \
  TestSupport/BoardJSON.swift '#""beBack":{"time":' '#""beback":{"time":'

# A release build that kept the sign-in hook.
start=$SECONDS
sed -i '' 's/#if DEBUG/#if true/' "$app/Data/UITestLaunch.swift" "$app/Data/Auth/SessionStore.swift"
if xcodebuild -project "$app.xcodeproj" -scheme ComeOnBackPager -destination 'generic/platform=iOS' \
  -derivedDataPath build -configuration Release CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO -quiet build > build.log 2>&1
then
  if scripts/check-release.sh "build/Build/Products/Release-iphoneos/$app.app" 2>&1 | tee check.log; then
    echo "::error::NOT CAUGHT: a release build with the hook"; missed=1
  elif grep -q "has the UI test hooks" check.log; then
    echo "RED as it should be: a release build with the hook ($((SECONDS - start)) s)"
  else
    echo "::error::the release check failed for another reason"; missed=1
  fi
else
  grep error: build.log; echo "::error::the release fault does not compile"; missed=1
fi
git checkout -q -- "$app"

exit $missed
