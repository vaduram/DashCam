#!/usr/bin/env bash
# usage: sim-screenshot.sh <app_path> <bundle_id> <device_name_prefix> <out_prefix> <screen>...
# Boots and installs once, then opens each demo screen (-demo -screen <screen>) and saves <out_prefix>-<screen>.png.
# SIM_LAUNCH_ARGS adds launch arguments, e.g. "-AppleLanguages (cs) -AppleLocale cs_CZ".
set -euo pipefail
APP="$1"; BID="$2"; KIND="$3"; PREFIX="$4"; shift 4

stamp() { echo "[$(date +%H:%M:%S)] $*"; }

# A screen that never launched or died after launch is recorded here; the script fails at the end, after every shot is taken.
rm -f "$PREFIX-crashed.txt"

UDID=$(bash "$(dirname "$0")/sim-udid.sh" "$KIND")
stamp "Using $KIND simulator $UDID"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
stamp "Booted"
xcrun simctl status_bar "$UDID" override --time 9:41 2>/dev/null || true
xcrun simctl ui "$UDID" appearance "${APPEARANCE:-light}" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
stamp "Installed"

for screen in "$@"; do
    # shellcheck disable=SC2086 # SIM_LAUNCH_ARGS is a list of words
    if ! launched=$(xcrun simctl launch --terminate-running-process "$UDID" "$BID" -demo -screen "$screen" ${SIM_LAUNCH_ARGS:-}); then
        echo "::error::$screen: the app could not be launched, so there is no screenshot"
        echo "$screen" >> "$PREFIX-crashed.txt"
        continue
    fi
    pid=${launched##*: }
    sleep 4
    # A demo screen that crashes leaves the home screen in the shot; flag it instead of passing silently.
    if [ -n "$pid" ] && ! xcrun simctl spawn "$UDID" launchctl list 2>/dev/null | awk '{print $1}' | grep -qx "$pid"; then
        echo "::error::$screen: the app was not running 4 s after launch (crashed), so its screenshot may show the home screen"
        echo "$screen" >> "$PREFIX-crashed.txt"
    fi
    xcrun simctl io "$UDID" screenshot "$PREFIX-$screen.png" >/dev/null 2>&1
    stamp "$screen"
done

if [ -s "$PREFIX-crashed.txt" ]; then
    echo "::error::$(wc -l < "$PREFIX-crashed.txt" | tr -d ' ') screen(s) crashed or could not be launched: $(tr '\n' ' ' < "$PREFIX-crashed.txt")"
    exit 1
fi
