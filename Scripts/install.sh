#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh release
mkdir -p "$HOME/Applications"
target="$HOME/Applications/NexusBar.app"
if [[ -e "$target" ]]; then
    mv "$target" "$target.backup-$(date +%s)"
fi
ditto dist/NexusBar.app "$target"
open "$target"
