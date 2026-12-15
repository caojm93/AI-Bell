#!/bin/bash
# Usage: ./scripts/build_release_tool.sh /path/to/output
set -euo pipefail
: "${AI_BELL_CODESIGN_IDENTITY:?Set the signing certificate fingerprint}"
swiftc "$(dirname "$0")/sparkle_release.swift" -o "$1"
codesign --force --options runtime --identifier cn.growhub.aibell.release --sign "$AI_BELL_CODESIGN_IDENTITY" "$1"
