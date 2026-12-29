#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/compile.sh test
.build/Checks
