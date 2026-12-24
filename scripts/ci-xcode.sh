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

# Script checks: no Xcode or phone needed, so they run before taking the lock.
for S in scripts/install_device.sh scripts/xcode-lock.sh scripts/ci-xcode.sh; do bash -n "$S"; done
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts/tests -v

. scripts/xcode-lock.sh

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
