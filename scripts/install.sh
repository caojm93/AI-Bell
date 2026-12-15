#!/bin/bash

set -euo pipefail

script_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repository_directory="$(dirname "$script_directory")"
derived_data_directory="$(mktemp -d "${TMPDIR:-/tmp}/ai-bell-install.XXXXXX")"
install_directory="${AI_BELL_INSTALL_DIR:-/Applications}"
built_application="$derived_data_directory/Build/Products/Release/AI Bell.app"
installed_application="$install_directory/AI Bell.app"

cleanup() {
    rm -rf "$derived_data_directory"
}
trap cleanup EXIT

if ! command -v xcodebuild >/dev/null 2>&1; then
    printf 'AI Bell requires Xcode 27 or newer.\n' >&2
    exit 1
fi

printf 'Building AI Bell…\n'
xcodebuild \
    -quiet \
    -project "$repository_directory/AIBell.xcodeproj" \
    -scheme AIBell \
    -configuration Release \
    -destination 'platform=macOS' \
    -derivedDataPath "$derived_data_directory" \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_HARDENED_RUNTIME=NO \
    build

cp "$repository_directory/LICENSE" "$repository_directory/NOTICE" "$built_application/Contents/Resources/"

# Prefer a persistent signing identity (Developer ID or Apple Development) so
# macOS Keychain ACLs keep recognizing AI Bell across upgrades instead of
# re-prompting on every ad-hoc rebuild.
codesign_identity="${AI_BELL_CODESIGN_IDENTITY:-}"
if [[ -z "$codesign_identity" ]]; then
    codesign_identity="$(
        security find-identity -v -p codesigning 2>/dev/null |
            awk '/Developer ID Application:/ { print $2; exit }'
    )"
fi
if [[ -z "$codesign_identity" ]]; then
    codesign_identity="$(
        security find-identity -v -p codesigning 2>/dev/null |
            awk '/Apple Development:/ { print $2; exit }'
    )"
fi

if [[ -n "$codesign_identity" ]]; then
    printf 'Signing with persistent identity %s…\n' "$codesign_identity"
    /usr/bin/codesign --force --sign "$codesign_identity" "$built_application"
else
    printf 'Signing ad-hoc (no persistent certificate found)…\n'
    /usr/bin/codesign --force --deep --sign - "$built_application"
fi
/usr/bin/codesign --verify --deep --strict "$built_application"

if pgrep -x "AI Bell" >/dev/null 2>&1; then
    printf 'Stopping running AI Bell…\n'
    killall "AI Bell" 2>/dev/null || true
    for _ in {1..20}; do
        if ! pgrep -x "AI Bell" >/dev/null 2>&1; then
            break
        fi
        sleep 0.1
    done
fi

mkdir -p "$install_directory"
rm -rf "$installed_application"
/usr/bin/ditto "$built_application" "$installed_application"

if [[ "${AI_BELL_SKIP_OPEN:-0}" != "1" ]]; then
    open "$installed_application"
fi

printf 'Installed AI Bell at %s\n' "$installed_application"
