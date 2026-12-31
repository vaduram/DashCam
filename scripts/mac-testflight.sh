#!/usr/bin/env bash
# usage: bash scripts/mac-testflight.sh [team ID] [bundle ID]
# Uploads the newest commit to App Store Connect, where TestFlight offers it to the testers.
# It runs scripts/mac-update.sh, which takes and keeps the two IDs, archives the app and hands the archive to
# Apple. The bundle ID has to be the one of the app record in App Store Connect. Apple is reached with the account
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
said=$(mktemp)
if ! xcodebuild -quiet -project DashCam.xcodeproj -scheme iOSApp -configuration Release \
	-destination 'generic/platform=iOS' -archivePath "$archive" -allowProvisioningUpdates archive 2>&1 | tee "$said"
then
	if grep -q 'cannot be registered to your development team' "$said"; then
		echo "Another team holds this bundle ID. Give the one of your app record in App Store Connect (App Information):" >&2
		echo "bash scripts/mac-testflight.sh <bundle ID>" >&2
	fi
	exit 1
fi

read_archive() {
	/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:$1" "$archive/Info.plist"
}
name="$(read_archive CFBundleIdentifier) $(read_archive CFBundleShortVersionString) ($(read_archive CFBundleVersion))"

echo "Uploading $name"
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist scripts/testflight-export.plist \
	-exportPath "$(mktemp -d)" -allowProvisioningUpdates

echo "Uploaded $name. App Store Connect lists it under TestFlight once it has processed it."
