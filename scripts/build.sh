#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -eq 1 && $1 == --universal ]]; then
    set -- --arch arm64 --arch x86_64
elif [[ $# -ne 0 ]]; then
    echo "Usage: $0 [--universal]" >&2
    exit 2
fi
swift build -j 4 -c release "$@"
binary="$(swift build -c release "$@" --show-bin-path)/doornamer"
mkdir -p dist
staging="$(mktemp -d dist/.pack.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
app="$staging/doornamer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Packaging/Doornamer.icns "$app/Contents/Resources/Doornamer.icns"
install -m 755 "$binary" "$app/Contents/MacOS/doornamer"
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier local.doornamer.app "$app"
codesign --verify --strict "$app"
if [[ -e dist/doornamer.app ]]; then mv dist/doornamer.app "$staging/old.app"; fi
if ! mv "$app" dist/doornamer.app; then
    if [[ -d "$staging/old.app" ]]; then mv "$staging/old.app" dist/doornamer.app; fi
    exit 1
fi
echo "$PWD/dist/doornamer.app"
