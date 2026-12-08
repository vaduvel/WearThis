#!/bin/bash
set -euo pipefail
export LC_ALL=C
umask 077
stage="${1:?pass staged probe directory}"
phone="${2:?pass only the approved paired test device}"
restore="${3:?pass its exact prior signed WearThis Lab.app}"
signed_identity="${4:?pass signing identity hash matching source and restore}"
derived_app="${5:?pass original signed scratch build path}"
shift 5
test "$#" -gt 0
cd "$stage"
app="$PWD/WearThisLabProbe.app"
plugin="$app/PlugIns/WearThisTests.xctest"
test -d "$restore"
test ! -e "$restore/PlugIns"
for p in "$app" "$restore" "$derived_app"; do
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$p/Info.plist")" = ro.wearthis.ios.lab
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$p/Info.plist")" = 3
done
codesign --verify --deep --strict "$restore"
codesign -d --xml --entitlements - "$derived_app" > entitlements.plist
codesign -d --xml --entitlements - "$restore" > restore-entitlements.plist
cmp entitlements.plist restore-entitlements.plist
codesign --force --sign "$signed_identity" --preserve-metadata=entitlements,flags,runtime "$plugin"
codesign --force --sign "$signed_identity" --entitlements entitlements.plist --generate-entitlement-der "$app"
codesign --verify --deep --strict "$app"
xcrun devicectl device info apps --timeout 15 --device "$phone" > apps-before.txt
grep -Fq 'ro.wearthis.ios.lab' apps-before.txt
restore_app() {
  set -e
  xcrun devicectl device install app --timeout 90 --device "$phone" "$restore" > restore.log 2>&1
  xcrun devicectl device info apps --timeout 15 --device "$phone" > apps-after.txt
}
trap restore_app EXIT
for test_case in "$@"; do
  [[ "$test_case" =~ ^[A-Za-z0-9_]+/[A-Za-z0-9_]+$ ]] || exit 64
  dir="${test_case##*/}"
  mkdir "$dir"
  status=0
  xcodebuild -xctestrun "$PWD/Probe.xctestrun" -destination "id=$phone" -parallel-testing-enabled NO \
    "-only-testing:WearThisTests/$test_case" -resultBundlePath "$PWD/$dir/result.xcresult" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 180 \
    test-without-building > "$dir/test.log" 2>&1 || status=$?
  printf '%s\t%s\n' "$test_case" "$status" | tee -a status.tsv
  if [ -d "$dir/result.xcresult" ]; then
    xcrun xcresulttool export attachments --path "$dir/result.xcresult" --output-path "$dir/attachments" > "$dir/attachments.log" 2>&1 || true
  fi
done
restore_app
trap - EXIT
