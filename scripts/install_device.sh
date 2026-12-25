#!/usr/bin/env bash
# Build the app signed for a paired iPhone, install it over the existing app (Wi-Fi or cable)
# and check that the phone now has this build. The app is never removed from the phone first,
# so its data stays.
#
#   scripts/install_device.sh [device]     device: name or udid (or set DEVICE_ID)
#   CONFIGURATION=Debug scripts/install_device.sh
#
# Exit codes are listed in scripts/README.md.
set -euo pipefail

if [ $# -gt 1 ] || [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  echo "usage: install_device.sh [device name or udid]" >&2
  exit 2
fi

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || unset DEVELOPER_DIR
export PYTHONDONTWRITEBYTECODE=1

BUNDLE_ID=com.hitorro.NutritionTracker
CONFIGURATION="${CONFIGURATION:-Release}"
WANT="${1:-${DEVICE_ID:-}}"
HELPER=scripts/lib/install_device.py
OUT=build/device-install
mkdir -p "$OUT"

die() { local code=$1; shift; echo "install_device: $*" >&2; exit "$code"; }
classify() { local rc=0; python3 "$HELPER" classify "$1" "$2" || rc=$?; exit "$rc"; }

rm -f "$OUT/list.json"
xcrun devicectl list devices --json-output "$OUT/list.json" \
  || die 1 "'xcrun devicectl list devices' failed (see above)"
PICKED=$(python3 "$HELPER" pick "$OUT/list.json" "$WANT")
IFS=$'\t' read -r UDID NAME <<<"$PICKED"
echo "device: $NAME ($UDID)"

IDENTITIES=$(security find-identity -v -p codesigning 2>&1 || true)
case "$IDENTITIES" in
  *"Apple Development"* | *"iPhone Developer"*) ;;
  *) die 15 "no Apple Development signing identity that this user can read: create one in" \
       "Xcode > Settings > Accounts, for the user that runs this (the Jenkins agent)" ;;
esac

# One Xcode job at a time on this host. This sets the EXIT trap that releases the lock.
. scripts/xcode-lock.sh

rm -f "$OUT/apps.json" "$OUT/build.log" "$OUT/install.log"
# Only this build's own output, so that an app left by an earlier run cannot be installed.
APP="$OUT/DerivedData/Build/Products/$CONFIGURATION-iphoneos/NutritionTracker.app"
rm -rf "$APP"
# A build number no earlier install has, so that reading it back proves this install.
STAMP=$(date +%s)

echo "building $CONFIGURATION, build number $STAMP"
if ! xcodebuild -project NutritionTracker.xcodeproj -scheme NutritionTracker \
    -configuration "$CONFIGURATION" -destination "id=$UDID" \
    -derivedDataPath "$OUT/DerivedData" -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION="$STAMP" build 2>&1 | tee "$OUT/build.log"; then
  classify build "$OUT/build.log"
fi
[ -d "$APP" ] || die 18 "the build produced no app at $APP"

echo "installing on $NAME"
if ! xcrun devicectl device install app --device "$UDID" "$APP" 2>&1 | tee "$OUT/install.log"; then
  classify install "$OUT/install.log"
fi

xcrun devicectl device info apps --device "$UDID" --bundle-id "$BUNDLE_ID" \
  --json-output "$OUT/apps.json" \
  || die 20 "installed, but the app's version could not be read back from $NAME"
INSTALLED=$(python3 "$HELPER" verify "$OUT/apps.json" "$APP/Info.plist" "$BUNDLE_ID" "$STAMP")
IFS=$'\t' read -r VERSION BUILD_NUMBER <<<"$INSTALLED"
echo "SUCCESS: installed version $VERSION (build $BUILD_NUMBER) on $NAME"
