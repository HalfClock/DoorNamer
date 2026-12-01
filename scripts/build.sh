#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --universal ) ]]; then
    echo "Usage: $0 [--universal]" >&2
    exit 2
fi

build_binary() {
    local destination="$1" bin_dir
    shift
    swift build -j 4 -c release "$@"
    bin_dir="$(swift build -c release "$@" --show-bin-path)"
    install -m 755 "$bin_dir/doornamer" "$destination"
}

mkdir -p dist
staging="$(mktemp -d dist/.pack.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
app="$staging/doornamer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 644 Packaging/Doornamer.icns "$app/Contents/Resources/Doornamer.icns"
binary="$app/Contents/MacOS/doornamer"
if [[ ${1:-} == --universal ]]; then
    build_binary "$staging/arm64" --arch arm64
    build_binary "$staging/x86_64" --arch x86_64
    lipo -create "$staging/arm64" "$staging/x86_64" -output "$binary"
    chmod 755 "$binary"
else
    build_binary "$binary"
fi
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier local.doornamer.app "$app"
codesign --verify --strict "$app"
if [[ -e dist/doornamer.app ]]; then mv dist/doornamer.app "$staging/old.app"; fi
if ! mv "$app" dist/doornamer.app; then
    if [[ -d "$staging/old.app" ]]; then mv "$staging/old.app" dist/doornamer.app; fi
    exit 1
fi
echo "$PWD/dist/doornamer.app"
