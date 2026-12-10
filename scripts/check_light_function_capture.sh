#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Holds a spot light shaped by a checker light function to its stored
# capture: renders the light_function_capture project (a spot straight down
# on a plain floor, its colour multiplied by the checker graph
# content/shaders/lights/checker.matgraph.json, seen by a fixed camera) on
# lavapipe at 640x360 and compares its screenshot with
# captures/light_functions/checker_spot.png through the engine's
# compare_capture.py image mode, which fails when more than a share of the
# pixels differs by more than a tolerance in any channel.
#
# The clock takes a fixed step per frame (--frame-time) and nothing in the
# scene moves, so the last frame is the same run to run on one Mesa; the
# check prints the Mesa it runs on, so a difference after a runner update
# shows which one moved. --update rewrites the reference from this run.
#
# Usage: scripts/check_light_function_capture.sh [options]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the capture, the difference image and the log go (default:
#                     build-logs/light-function-capture)
#   --frames <n>      frames the run renders; the screenshot is the last (default: 60)
#   --validation      run with the Khronos validation layer, so a validation message fails the run
#   --update          write the capture to captures/light_functions/ instead of comparing
#   -h, --help        print this help
#
# Needs: python3, xvfb-run, the Vulkan loader and Mesa's lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# How far the capture may move from its reference: a pixel differs when any
# channel moves by more than the tolerance, and the check fails when more
# than the share below of the pixels differ.
tolerance=2
max_differing=0.001

reference=captures/light_functions/checker_spot.png
runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/light-function-capture
frames=60
layers=
update=0
while [ $# -gt 0 ]; do
    case "$1" in
        --runner) runner=$2; shift ;;
        --scripts) scripts=$2; shift ;;
        --out) out=$2; shift ;;
        --frames) frames=$2; shift ;;
        --validation) layers=VK_LAYER_KHRONOS_validation ;;
        --update) update=1 ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        *) echo "check_light_function_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
    esac
    shift
done
if [ ! -x "$runner" ]; then
    echo "check_light_function_capture.sh: no runner at $runner" >&2
    exit 2
fi
if [ "$update" = 0 ] && [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_light_function_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi

mesa=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null || true)
echo "Mesa: ${mesa:-unknown (no mesa-vulkan-drivers package)}"

rm -rf "$out"
mkdir -p "$out"
capture="$out/checker_spot.png"
log="$out/checker_spot.log"
if ! env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS="$layers" \
    ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
    xvfb-run -a "$runner" --project projects/light_function_capture --width 640 --height 360 --frames "$frames" \
    --frame-time 0.0166667 --fail-on-error --screenshot "$capture" > "$log" 2>&1; then
    grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
    echo "check_light_function_capture.sh: FAILED, the run failed, see $log"
    exit 1
fi

if [ "$update" = 1 ]; then
    mkdir -p "$(dirname "$reference")"
    cp "$capture" "$reference"
    echo "check_light_function_capture.sh: wrote $reference on Mesa ${mesa:-unknown}"
    exit 0
fi
if [ ! -f "$reference" ]; then
    echo "check_light_function_capture.sh: FAILED, no reference at $reference (take it with --update)"
    exit 1
fi
if ! python3 "$scripts/compare_capture.py" image "$reference" "$capture" \
    --tolerance "$tolerance" --max-differing "$max_differing" --diff "$out/diff.png"; then
    echo "check_light_function_capture.sh: FAILED (capture in $out)"
    exit 1
fi
echo "check_light_function_capture.sh: the capture matches its reference"
