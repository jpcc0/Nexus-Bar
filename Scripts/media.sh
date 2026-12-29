#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v ffmpeg >/dev/null || { echo "Install ffmpeg to encode the README tour."; exit 1; }
Scripts/compile.sh
mkdir -p .build/tour Docs
export TZ=UTC
.build/NexusBar --snapshots
.build/NexusBar --tour
ffmpeg -hide_banner -loglevel error -y -framerate 4 -i .build/tour/frame-%03d.png \
  -filter_complex "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" \
  -frames:v 48 -map_metadata -1 -loop 0 .build/Tour.gif
cp .build/Tour.gif Docs/Tour.gif
cp .build/Host-Overview-false.png Docs/Overview.png
cp .build/Host-Network-true.png Docs/Topology.png
cp .build/Host-MacBook-true.png Docs/MacBook.png
