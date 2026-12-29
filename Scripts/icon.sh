#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/clang
swiftc -parse-as-library -target "$(uname -m)-apple-macos13.0" -module-cache-path "$PWD/.build/clang" Scripts/Icon.swift -o .build/icon
.build/icon
