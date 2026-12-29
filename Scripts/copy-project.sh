#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$HOME/Developer/NexusBar"
mkdir -p "$HOME/Developer"
mkdir "$dest" || { echo "Cannot create $dest. No existing project was replaced."; exit 1; }
for path in .gitignore Package*.swift README.md Docs Examples Resources Scripts Sources Tests; do
    ditto "$path" "$dest/$path"
done
echo "Project copied to $dest"
