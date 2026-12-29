#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/clang
target="$(uname -m)-apple-macos13.0"
sdk=$(xcrun --sdk macosx --show-sdk-path)
clang -target "$target" -isysroot "$sdk" -ISources/Hardware/include -O2 -c Sources/Hardware/Hardware.c -o .build/Hardware.o
binary=.build/NexusBar
flags=(-target "$target" -sdk "$sdk" -module-cache-path "$PWD/.build/clang" -I Sources/Hardware/include -parse-as-library)
if swiftc --version | grep -Eq "Swift version ([6-9]|[1-9][0-9])\."; then flags+=(-swift-version 6); fi
if [[ "$*" == *release* ]]; then flags+=(-O -whole-module-optimization); fi
if [[ "$*" == *test* ]]; then binary=.build/Checks; flags+=(-D CHECKS Tests/*.swift); fi
swiftc "${flags[@]}" -j 6 Sources/NexusBar/*.swift -Xlinker .build/Hardware.o -lsqlite3 -framework IOKit -o "$binary"
