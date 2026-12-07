#!/bin/bash
set -euo pipefail

app=$1
identity=${RCAPTURE_SIGN_IDENTITY:-${FRAMECAPTURE_SIGN_IDENTITY:--}}
flags=(--force --sign "$identity")
if [[ ${RCAPTURE_DISTRIBUTION:-${FRAMECAPTURE_DISTRIBUTION:-0}} == 1 ]]; then
    if [[ "$identity" == - ]]; then
        printf '%s\n' 'Distribution requires a Developer ID signing identity.' >&2
        exit 1
    fi
    flags+=(--options runtime --timestamp)
fi

framework="$app/Contents/Frameworks/Sparkle.framework"
version="$framework/Versions/Current"
codesign "${flags[@]}" --identifier org.sparkle-project.Sparkle.Autoupdate "$version/Autoupdate"
codesign "${flags[@]}" "$version/Updater.app"
for service in "$version"/XPCServices/*.xpc; do
    if [[ -d "$service" ]]; then
        codesign "${flags[@]}" "$service"
    fi
done
codesign "${flags[@]}" "$framework"
codesign "${flags[@]}" "$app"
codesign --verify --deep --strict "$app"
