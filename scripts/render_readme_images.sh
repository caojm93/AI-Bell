#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/aibell-images.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp docs/images/app-icon.png "$work/"
TEST_RUNNER_AIBELL_SHOWCASE_DIR="$work" xcodebuild -quiet test \
    -project AIBell.xcodeproj -scheme AIBell -destination "platform=macOS,arch=$(uname -m)" \
    -only-testing:AIBellTests/ReadmeShowcaseTests CODE_SIGNING_ALLOWED=NO "$@"
cp "$work"/{overview,alerts}-{zh,en}.png docs/images/
