#!/usr/bin/env bash
# CI gate for the Jenkins pr-check (Mac agent): build the app and run the unit tests on an
# iOS Simulator with code signing off. Run from anywhere; it cds to the repository root.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodebuild >/dev/null 2>&1 && [ ! -d /Applications/Xcode.app ]; then
  echo "xcodebuild not found: this gate needs a Mac with Xcode (Jenkins agent label 'macos')" >&2
  exit 1
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || unset DEVELOPER_DIR

LOCK="$HOME/.cloudstack-xcode.lock"
XL_ID="${CWS_WORKFLOW_RUN_ID:-${BUILD_TAG:-run-$$}}"
XL_LIMIT="${CWS_STAGE_TIMEOUT_SECONDS:-2700}"
XL_MARGIN=$((XL_LIMIT / 10)); [ "$XL_MARGIN" -le 300 ] || XL_MARGIN=300
XL_WAIT=$((XL_LIMIT - XL_MARGIN))
xl_field() { sed -n "s/^$1=//p" "$LOCK/holder" 2>/dev/null | head -n1; }
xl_desc() {
  local xl_s
  if [ -f "$LOCK/holder" ]; then
    xl_s=$(xl_field start)
    echo "id=$(xl_field id) pid=$(xl_field pid) start=$xl_s ($(( $(date +%s) - ${xl_s:-0} ))s ago)"
  else
    echo "an Xcode job that recorded no holder"
  fi
}
xl_alive() { local xl_p; xl_p=$(xl_field pid); [ -n "$xl_p" ] && kill -0 "$xl_p" 2>/dev/null; }
xl_old() { [ -n "$(find "$LOCK" -maxdepth 0 -mmin +60 2>/dev/null || true)" ]; }
xl_take() {
  mkdir "$LOCK" 2>/dev/null || return 1
  { echo "id=$XL_ID"; echo "pid=$$"; echo "start=$(date +%s)"; } > "$LOCK/holder.$$" && mv "$LOCK/holder.$$" "$LOCK/holder" || { rmdir "$LOCK" 2>/dev/null; return 1; }
}
xl_reclaim() {
  local xl_m="$LOCK.reclaim"
  find "$xl_m" -maxdepth 0 -mmin +1 -exec rm -rf {} + 2>/dev/null || true
  mkdir "$xl_m" 2>/dev/null || return 1
  if { [ "$1" = dead ] && [ -f "$LOCK/holder" ] && ! xl_alive; } || { [ "$1" = old ] && xl_old; }; then rm -rf "$LOCK"; fi
  rmdir "$xl_m"
  [ ! -e "$LOCK" ]
}
xl_release() { if [ "$(xl_field pid)" = "$$" ]; then rm -rf "$LOCK"; fi; return 0; }
trap xl_release EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP
xl_n=0
until xl_take; do
  if [ -f "$LOCK/holder" ] && ! xl_alive; then
    echo "clearing $LOCK: its holder is gone ($(xl_desc))"
    if xl_reclaim dead; then continue; fi
  elif xl_old; then
    echo "clearing $LOCK: older than 60m ($(xl_desc))"
    if xl_reclaim old; then continue; fi
  fi
  if [ "$xl_n" -ge "$XL_WAIT" ]; then
    echo "timed out after ${XL_WAIT}s waiting for $LOCK, held by $(xl_desc): one Xcode job at a time on this host (docs/EXECUTION_HOSTS.md)"
    exit 1
  fi
  if [ $((xl_n % 60)) -eq 0 ]; then echo "waiting for $LOCK (${xl_n}s of ${XL_WAIT}s), held by $(xl_desc)"; fi
  sleep 1
  xl_n=$((xl_n+1))
done
# end xcode lock

SCHEME="${SCHEME_IOS:-NutritionTracker}"
IPHONE=""; DEVICES=""; DEVERR=""
for TRY in 1 2 3; do
  OUTF=$(mktemp)
  DEVERR=$(xcrun simctl list devices available 2>&1 1>"$OUTF" || true)
  DEVICES=$(cat "$OUTF"); rm -f "$OUTF"
  IPHONE=$(printf '%s\n' "$DEVICES" | grep "iPhone" | head -n1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' || true)
  [ -n "$IPHONE" ] && break
  [ "$TRY" -lt 3 ] && sleep 5
done
if [ -z "$IPHONE" ]; then
  echo "no available iPhone simulator after 3 attempts"
  printf '%s\n' "$DEVICES"; xcrun simctl list runtimes || true; printf '%s\n' "$DEVERR"
  exit 1
fi
echo "scheme=$SCHEME destination=id=$IPHONE"

# XCODE_TESTS: unit (default), ui (UI tests only) or all.
case "${XCODE_TESTS:-unit}" in
  unit) TEST_SCOPE=-skip-testing:NutritionTrackerUITests ;;
  ui) TEST_SCOPE=-only-testing:NutritionTrackerUITests ;;
  all) TEST_SCOPE="" ;;
  *) echo "XCODE_TESTS must be unit, ui or all" >&2; exit 2 ;;
esac

mkdir -p build
xcodebuild -project NutritionTracker.xcodeproj -scheme "$SCHEME" \
  -destination "id=$IPHONE" -derivedDataPath build/DerivedData \
  -resultBundlePath "build/test-$(date +%s).xcresult" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" test ${TEST_SCOPE:+"$TEST_SCOPE"} 2>&1 | tee build/xcodebuild.log

# The Scenario Lab is debug only: build Release too and check that none of it ships.
xcodebuild -project NutritionTracker.xcodeproj -scheme "$SCHEME" -configuration Release \
  -destination "id=$IPHONE" -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" build 2>&1 | tee build/xcodebuild-release.log

DEBUG_APP=build/DerivedData/Build/Products/Debug-iphonesimulator/NutritionTracker.app
RELEASE_APP=build/DerivedData/Build/Products/Release-iphonesimulator/NutritionTracker.app
scenario_files() { find "$1" -name '*.scenario.json' | wc -l | tr -d ' '; }
fail() { echo "Scenario Lab check: $1" >&2; exit 1; }
# The Debug checks come first so that the Release ones cannot pass just by looking in the wrong way.
[ "$(scenario_files "$DEBUG_APP")" = 13 ] || fail "the Debug app does not hold the 13 scenario files"
grep -rqa ScenarioLab "$DEBUG_APP" || fail "the Lab was not found in the Debug app"
[ -d "$RELEASE_APP" ] || fail "no Release app at $RELEASE_APP"
[ "$(scenario_files "$RELEASE_APP")" = 0 ] || fail "the Release app holds scenario files"
if grep -rqa -e ScenarioLab -e ScenarioGenerator "$RELEASE_APP"; then fail "the Release app holds Lab code"; fi
echo "Scenario Lab check: present in Debug, absent from Release"
