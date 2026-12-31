#!/usr/bin/env bash
# usage: bash scripts/mac-testflight.sh [team ID]
# Uploads the newest commit to App Store Connect, where TestFlight offers it to the testers.
# It runs scripts/mac-update.sh, archives the app and hands the archive to Apple. Apple is reached with the account
# signed in to Xcode (Settings, Accounts); no password or key passes through this script.
# The archive lands in Xcode's own folder, so the Organizer lists it as well.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

xcode=$(xcodebuild -version | awk 'NR == 1 { print $2 }')
if [ "${xcode%%.*}" -lt 26 ]; then
	echo "App Store Connect takes uploads from Xcode 26 or later; this Mac has Xcode $xcode" >&2
	exit 1
fi

# macOS ships bash 3.2, where a bare "$@" without arguments fails under set -u.
bash scripts/mac-update.sh ${1+"$@"}

team=$(awk -F= '$1 == "team" { print $2 }' "$HOME/.dashcam-signing")
if [ -z "$team" ]; then
	echo "no signing team yet, give it once: bash scripts/mac-testflight.sh <team ID>" >&2
	exit 1
fi

build=$(git rev-list --count HEAD)
archive="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/DashCam $build $(date +%H.%M.%S).xcarchive"
mkdir -p "$(dirname "$archive")"

echo "Archiving build $build; this takes a few minutes"
xcodebuild -quiet -project DashCam.xcodeproj -scheme iOSApp -configuration Release \
	-destination 'generic/platform=iOS' -archivePath "$archive" -allowProvisioningUpdates archive

read_archive() {
	/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:$1" "$archive/Info.plist"
}
name="$(read_archive CFBundleIdentifier) $(read_archive CFBundleShortVersionString) ($(read_archive CFBundleVersion))"

echo "Uploading $name"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist scripts/testflight-export.plist \
	-exportPath "$(mktemp -d)" -allowProvisioningUpdates

echo "Uploaded $name. App Store Connect lists it under TestFlight once it has processed it."
