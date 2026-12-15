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
derived="${AI_BELL_DERIVED_DATA:-$work/derived}"
sparkle="$derived/SourcePackages/artifacts/sparkle/Sparkle"
xcodebuild -quiet -onlyUsePackageVersionsFromResolvedFile -project AIBell.xcodeproj -scheme AIBell -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO build
app="$derived/Build/Products/Release/AI Bell.app"
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == cn.growhub.aibell ]]
build=$(plutil -extract CFBundleVersion raw "$plist")
out="$PWD/dist/v$version-$build"
mkdir -p "$work/image" "$out"
lipo "$app/Contents/MacOS/AI Bell" -verify_arch arm64 x86_64
lipo "$app/Contents/Frameworks/Sparkle.framework/Sparkle" -verify_arch arm64 x86_64
# Strip linker debug paths before signing the distributed binary.
xcrun strip -S -x "$app/Contents/MacOS/AI Bell"
./scripts/sign_mac_app.sh "$app" "$AI_BELL_CODESIGN_IDENTITY" "$sparkle"
ditto "$app" "$work/image/AI Bell.app"
ln -s /Applications "$work/image/Applications"
mkdir "$work/feed"
zip="$work/feed/AI-Bell.zip"
ditto -c -k --keepParent "$app" "$zip"
unzip -tq "$zip"
cp "docs/releases/$version.md" "$work/feed/AI-Bell.md"
./scripts/build_release_tool.sh "$work/aibell-release"
"$work/aibell-release" "$plist" "$sparkle/bin/generate_appcast" "$work/feed"
feed="$work/feed/appcast.xml"
swift scripts/verify_update.swift "$plist" "$feed" "$zip"
hdiutil create -quiet -volname "AI Bell $version" -srcfolder "$work/image" -format UDZO "$work/AI-Bell.dmg"
hdiutil verify -quiet "$work/AI-Bell.dmg"
mv "$work/AI-Bell.dmg" "$zip" "$feed" "$out/"
cd "$out"
for name in AI-Bell.dmg AI-Bell.zip AI-Bell.apk; do
    [[ -f "$name" ]] || continue
    shasum -a 256 "$name" > "$name.sha256"
    shasum -a 256 -c "$name.sha256"
done
echo "AI Bell $version ($build) · $out"
