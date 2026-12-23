#!/bin/sh
# Assemble the offline SDK separately from the zero-preinstall macOS host.
set -eu
root=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
destination=${1:-"$root/.scratch/zbox-web-sdk"}
if [ -e "$destination" ] || [ -L "$destination" ]; then
    echo "Choose an unused output directory: $destination" >&2
    exit 1
fi
scratch="$root/.build/developer-tools"
swift build --disable-automatic-resolution --package-path "$root" --scratch-path "$scratch" \
    -c release --product ZBoxCLI
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/SDK"
cp -R "$root/SDK/." "$stage/SDK/"
cp "$scratch/release/ZBoxCLI" "$stage/SDK/zbox"
cp "$root/LICENSE" "$stage/SDK/LICENSE.txt"
cp "$scratch/checkouts/ZIPFoundation/LICENSE" "$stage/SDK/ZIPFoundation-LICENSE.txt"
# Use only files from the standalone kit and a disposable project for this smoke test.
(
    unset ZBOX_SDK_ROOT
    cd "$stage"
    ./SDK/zbox create demo --web
    ./SDK/zbox validate SDK/Examples/drafts
    ./SDK/zbox pack demo --output demo.zbox
    ./SDK/zbox inspect demo.zbox --json >/dev/null
    ./SDK/zbox validate demo.zbox --target windows-x86_64 --json >/dev/null
)
mkdir -p "$(dirname "$destination")"
mv "$stage/SDK" "$destination"
echo "Offline SDK for $(uname -m) at $destination"
