#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build.sh release
.build/NexusBar "${1:---benchmark}" | tee .build/performance.txt
awk '/^Measured seconds/ && $3 >= 44 { valid=1 } END { exit !valid }' .build/performance.txt
