#!/usr/bin/env bash
# Runs the reference analyser on any video from a terminal (needs ffmpeg and Swift).
# usage: scripts/analyze.sh input.mp4 > blueprint.json
set -euo pipefail
in=$1; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
IFS=, read -r w h rate < <(ffprobe -v error -select_streams v:0 -show_entries stream=width,height,avg_frame_rate -of csv=p=0 "$in")
fps=$(awk -F/ '{printf "%.6f", $1/($2?$2:1)}' <<<"$rate")
read -r aw ah < <(awk -v w="$w" -v h="$h" 'BEGIN{m=w>h?w:h; printf "%d %d\n", int(w*80/m+.5)*2, int(h*80/m+.5)*2}')
ffmpeg -v error -i "$in" -vf "fps=$fps,scale=$aw:$ah:flags=area,format=rgba" -f rawvideo "$tmp/v"
args=("$w" "$h" "$fps" "$aw" "$ah" "$tmp/v")
if ffmpeg -v error -i "$in" -vn -ac 1 -ar 22050 -f f32le "$tmp/a" 2>/dev/null; then args+=("$tmp/a" 22050); fi
cd "$(dirname "$0")/../Packages/ZMFCore"
${ZMF_ANALYZE:-swift run -c release zmf-analyze} "${args[@]}"
