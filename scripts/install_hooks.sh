#!/bin/bash
# Install only in the current repo. An already downloaded archive may be passed as $1.
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$(git rev-parse --git-common-dir)/ai-bell-tools"
hooks="$(git config --get core.hooksPath || true)"
if [[ -z "$hooks" ]]; then
    for hook in "$(git rev-parse --git-common-dir)"/hooks/*; do
        if [[ -f "$hook" && -x "$hook" && "$hook" != *.sample ]]; then
            hooks="$(dirname "$hook")"
            break
        fi
    done
fi

version=8.30.1
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) platform=darwin_arm64; digest=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5 ;;
    Darwin-x86_64) platform=darwin_x64; digest=dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709 ;;
    Linux-x86_64) platform=linux_x64; digest=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
    Linux-aarch64) platform=linux_arm64; digest=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080 ;;
    *) echo "Unsupported platform for the pinned Gitleaks release" >&2; exit 1 ;;
esac
work=$(mktemp -d "${TMPDIR:-/tmp}/aibell-hooks.XXXXXX")
trap 'rm -rf "$work"' EXIT
if [[ $# -gt 0 ]]; then
    cp "$1" "$work/tool.tar.gz"
else
    curl --disable --proto '=https' --retry 3 -fsSL \
        "https://github.com/gitleaks/gitleaks/releases/download/v$version/gitleaks_${version}_$platform.tar.gz" \
        -o "$work/tool.tar.gz"
fi
(cd "$work" && echo "$digest  tool.tar.gz" | shasum -a 256 -c - && tar -xzf tool.tar.gz gitleaks)
mkdir -p "$tools"
install -m 755 "$work/gitleaks" "$tools/gitleaks"
if [[ -n "$hooks" && "$hooks" != .githooks ]]; then
    echo "Installed Gitleaks. Preserved hooks in $hooks. Chain .githooks/pre-commit from your pre-commit hook." >&2
    exit 1
fi
git config --local core.hooksPath .githooks
echo "Enabled Gitleaks $version for commits in this repository."
