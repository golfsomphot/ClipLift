#!/bin/sh
# Compiles the UIKit-free iOS engine sources for macOS and runs the harness.
# Usage: ./run_harness.sh [work_dir]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
CLASSES="$HERE/../Classes"
OUT="${TMPDIR:-/tmp}/ve_harness_bin"
mkdir -p "$OUT"
xcrun swiftc -O -parse-as-library -swift-version 5 \
  "$CLASSES/FilterPipeline.swift" "$CLASSES/VideoInspector.swift" "$CLASSES/FrameAnalyzer.swift" \
  "$CLASSES/PreviewEngine.swift" "$CLASSES/ExportEngine.swift" "$HERE/main.swift" \
  -o "$OUT/harness"
"$OUT/harness" "${1:-${TMPDIR:-/tmp}}"
