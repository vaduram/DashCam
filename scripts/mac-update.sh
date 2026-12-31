#!/usr/bin/env bash
# usage: bash scripts/mac-update.sh [team ID] [bundle ID]
# Pulls the current branch when the repository has a remote, then regenerates DashCam.xcodeproj without losing the
# signing: a team ID given here wins, else the team picked in Xcode is read from the old project. A bundle ID given
# here replaces the one in project.yml, which only one team can register. Both are kept in ~/.dashcam-signing, so
# later runs need no argument.
# The build number becomes the number of commits, so an upload from a newer commit carries a higher one.
# XcodeGen comes from PATH, else ~/xcodegen-dist; if neither exists, the version CI uses is downloaded there.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

saved="$HOME/.dashcam-signing"
pbxproj=DashCam.xcodeproj/project.pbxproj

team=""
bundle=""
if [ -f "$saved" ]; then
	team=$(awk -F= '$1 == "team" { print $2 }' "$saved")
	bundle=$(awk -F= '$1 == "bundle" { print $2 }' "$saved")
fi
if [ -f "$pbxproj" ]; then
	found=$(grep -oE 'DEVELOPMENT_TEAM = "?[A-Z0-9]{10}"?;' "$pbxproj" | head -n 1 | sed -E 's/.* = "?([A-Z0-9]+)"?;/\1/' || true)
	if [ -n "$found" ]; then team=$found; fi
fi
team_shape='^[A-Z0-9]{10}$'
bundle_shape='^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'
for given; do
	if [[ "$given" =~ $team_shape ]]; then
		team=$given
	elif [[ "$given" =~ $bundle_shape ]]; then
		bundle=$given
	else
		echo "\"$given\" is neither a team ID (ten capital letters and digits, developer.apple.com/account," >&2
		echo "Membership details) nor a bundle ID (like com.example.dashcam)" >&2
		exit 1
	fi
done
printf 'team=%s\nbundle=%s\n' "$team" "$bundle" > "$saved"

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
if [ -z "$bundle" ]; then
	bundle=$(awk '$1 == "PRODUCT_BUNDLE_IDENTIFIER:" { print $2; exit }' project.yml)
fi
spec=project.local.yml
sed -e "s/^    DEVELOPMENT_TEAM: \"\"\$/    DEVELOPMENT_TEAM: \"$team\"/" \
	-e "s/^    CURRENT_PROJECT_VERSION: \"1\"\$/    CURRENT_PROJECT_VERSION: \"$build\"/" \
	-e "s/^\(        PRODUCT_BUNDLE_IDENTIFIER: \).*\$/\1$bundle/" project.yml > "$spec"
if [ -n "$team" ] && ! grep -q "^    DEVELOPMENT_TEAM: \"$team\"\$" "$spec"; then
	echo "warning: the team line in project.yml has changed, pick the Team in Xcode again" >&2
fi
if ! grep -q "^    CURRENT_PROJECT_VERSION: \"$build\"\$" "$spec"; then
	echo "warning: the build number line in project.yml has changed, the app keeps the number written there" >&2
fi
if ! grep -qxF "        PRODUCT_BUNDLE_IDENTIFIER: $bundle" "$spec"; then
	echo "warning: the bundle ID line in project.yml has changed, the app keeps the ID written there" >&2
fi
"$xcodegen" generate --spec "$spec"

echo "team: ${team:-none}, bundle ID: $bundle, build: $build"
if [ -z "$team" ]; then
	echo "Give this script your team ID once, or pick your Team in Xcode (target iOSApp, Signing & Capabilities); the next run keeps it."
fi
