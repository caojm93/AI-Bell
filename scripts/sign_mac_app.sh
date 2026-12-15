#!/bin/bash
# Use the same inside-out signature order for local installs and release builds.
set -euo pipefail
app=$1
identity=$2
package=$3
framework="$app/Contents/Frameworks/Sparkle.framework"
components="$framework/Versions/Current"
cp "$(dirname "$0")"/../{LICENSE,NOTICE} "$app/Contents/Resources/"
cp "$package/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
# Both local installs and releases must drop the linker's absolute object paths.
xcrun strip -S -x "$app/Contents/MacOS/AI Bell"
sign=(/usr/bin/codesign --force --options runtime --sign "$identity")
"${sign[@]}" "$components/XPCServices/Installer.xpc"
"${sign[@]}" --preserve-metadata=entitlements "$components/XPCServices/Downloader.xpc"
"${sign[@]}" "$components/Autoupdate"
"${sign[@]}" "$components/Updater.app"
"${sign[@]}" "$framework"
"${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
python3 "$(dirname "$0")/verify_mac_privacy.py" "$app"
