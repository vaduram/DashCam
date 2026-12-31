#!/usr/bin/env bash
# usage: bash scripts/mac-update.sh [team ID]
# Pulls the current branch when the repository has a remote, then regenerates DashCam.xcodeproj without losing the
# signing team: a team ID given here wins, else the team picked in Xcode is read from the old project. Either way
# it is kept in ~/.dashcam-signing, so later runs need no argument.
# The build number becomes the number of commits, so an upload from a newer commit carries a higher one.
# XcodeGen comes from PATH, else ~/xcodegen-dist; if neither exists, the version CI uses is downloaded there.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

saved="$HOME/.dashcam-signing"
pbxproj=DashCam.xcodeproj/project.pbxproj

team=""
if [ -f "$saved" ]; then
	team=$(awk -F= '$1 == "team" { print $2 }' "$saved")
fi
if [ -f "$pbxproj" ]; then
	found=$(grep -oE 'DEVELOPMENT_TEAM = "?[A-Z0-9]{10}"?;' "$pbxproj" | head -n 1 | sed -E 's/.* = "?([A-Z0-9]+)"?;/\1/' || true)
	if [ -n "$found" ]; then team=$found; fi
fi
if [ $# -gt 0 ]; then
	if ! [[ "$1" =~ ^[A-Z0-9]{10}$ ]]; then
		echo "a team ID is ten capital letters and digits (developer.apple.com/account, Membership details)" >&2
		exit 1
	fi
	team=$1
fi
printf 'team=%s\n' "$team" > "$saved"

if [ -n "$(git remote)" ]; then
	git pull --ff-only
fi

xcodegen=$(command -v xcodegen || true)
if [ -z "$xcodegen" ]; then
	xcodegen="$HOME/xcodegen-dist/xcodegen/bin/xcodegen"
	if [ ! -x "$xcodegen" ]; then
		workflow=.github/workflows/ci-apple.yml
		version=$(awk -F'"' '/^  XCODEGEN_VERSION:/ { print $2; exit }' "$workflow")
		sha256=$(awk -F'"' '/^  XCODEGEN_SHA256:/ { print $2; exit }' "$workflow")
		echo "Downloading XcodeGen $version (the version CI uses) to ~/xcodegen-dist"
		tmp=$(mktemp -d)
		curl -fsSL -o "$tmp/xcodegen.zip" "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
		echo "$sha256  $tmp/xcodegen.zip" | shasum -a 256 -c -
		rm -rf "$HOME/xcodegen-dist"
		unzip -q "$tmp/xcodegen.zip" -d "$HOME/xcodegen-dist"
	fi
fi

build=$(git rev-list --count HEAD)
spec=project.local.yml
sed -e "s/^    DEVELOPMENT_TEAM: \"\"\$/    DEVELOPMENT_TEAM: \"$team\"/" \
	-e "s/^    CURRENT_PROJECT_VERSION: \"1\"\$/    CURRENT_PROJECT_VERSION: \"$build\"/" project.yml > "$spec"
if [ -n "$team" ] && ! grep -q "^    DEVELOPMENT_TEAM: \"$team\"\$" "$spec"; then
	echo "warning: the team line in project.yml has changed, pick the Team in Xcode again" >&2
fi
if ! grep -q "^    CURRENT_PROJECT_VERSION: \"$build\"\$" "$spec"; then
	echo "warning: the build number line in project.yml has changed, the app keeps the number written there" >&2
fi
"$xcodegen" generate --spec "$spec"

echo "team: ${team:-none}, build: $build"
if [ -z "$team" ]; then
	echo "Give this script your team ID once, or pick your Team in Xcode (target iOSApp, Signing & Capabilities); the next run keeps it."
fi
