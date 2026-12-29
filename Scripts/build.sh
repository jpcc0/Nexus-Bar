#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/compile.sh "$@"
if [[ ! -e Resources/NexusBar.icns ]]; then Scripts/icon.sh; fi
app=dist/NexusBar.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/"
cp Resources/NexusBar.icns "$app/Contents/Resources/"
cp .build/NexusBar "$app/Contents/MacOS/"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
