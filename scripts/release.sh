#!/bin/sh
# Builds the ad-hoc signed release files:
#   build/CubiSpeaker-<version>.dmg  the main download: drag the app onto the Applications link
#   build/CubiSpeaker-<version>.zip  the same app, zipped
# The app is not notarized, so users open it once with "Open Anyway" in Privacy & Security.
set -eu

cd "$(dirname "$0")/.."

version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml | head -n 1)
if [ -z "$version" ]; then
    echo "release.sh: MARKETING_VERSION not found in project.yml" >&2
    exit 1
fi

archive="build/CubiSpeaker.xcarchive"
app="$archive/Products/Applications/CubiSpeaker.app"
zip="build/CubiSpeaker-$version.zip"
dmg="build/CubiSpeaker-$version.dmg"
staging="build/dmg-staging"

xcodegen generate

rm -f "$zip" "$dmg"
rm -rf "$staging"
rm -rf "$archive"
xcodebuild archive \
    -project CubiSpeaker.xcodeproj \
    -scheme CubiSpeaker \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -archivePath "$archive" \
    -quiet

if [ ! -d "$app" ]; then
    echo "release.sh: $app is missing after the archive" >&2
    exit 1
fi

codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$zip"

# The disk image holds the app and a link to /Applications, so installing is one drag.
mkdir -p "$staging"
ditto "$app" "$staging/CubiSpeaker.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "cubi speaker" -srcfolder "$staging" \
    -fs HFS+ -format UDZO -ov "$dmg" -quiet
rm -rf "$staging"

echo "$dmg"
echo "$zip"
