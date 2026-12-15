#!/bin/bash
# Build both Mac downloads from one signed app. Does not upload or notarize.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1#v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -f "docs/releases/$version.md" ]] || {
    echo "Expected a version with release notes in docs/releases" >&2; exit 1;
}
: "${AI_BELL_CODESIGN_IDENTITY:?Provide the fingerprint of the signing certificate}"
work=$(mktemp -d "${TMPDIR:-/tmp}/aibell-release.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcodebuild -quiet -project AIBell.xcodeproj -scheme AIBell -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "${AI_BELL_DERIVED_DATA:-$work/derived}" \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO build
app="${AI_BELL_DERIVED_DATA:-$work/derived}/Build/Products/Release/AI Bell.app"
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == cn.growhub.aibell ]]
build=$(plutil -extract CFBundleVersion raw "$plist")
out="$PWD/dist/v$version-$build"
mkdir -p "$work/image" "$out"
lipo "$app/Contents/MacOS/AI Bell" -verify_arch arm64 x86_64
cp LICENSE NOTICE "$app/Contents/Resources/"
codesign --force --options runtime --sign "$AI_BELL_CODESIGN_IDENTITY" "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$work/image/AI Bell.app"
ln -s /Applications "$work/image/Applications"
ditto -c -k --keepParent "$app" "$work/AI-Bell.zip"
unzip -tq "$work/AI-Bell.zip"
hdiutil create -quiet -volname "AI Bell $version" -srcfolder "$work/image" -format UDZO "$work/AI-Bell.dmg"
hdiutil verify -quiet "$work/AI-Bell.dmg"
mv "$work/AI-Bell.dmg" "$work/AI-Bell.zip" "$out/"
cd "$out"
for name in AI-Bell.dmg AI-Bell.zip AI-Bell.apk; do
    [[ -f "$name" ]] || continue
    shasum -a 256 "$name" > "$name.sha256"
    shasum -a 256 -c "$name.sha256"
done
echo "AI Bell $version ($build) · $out"
