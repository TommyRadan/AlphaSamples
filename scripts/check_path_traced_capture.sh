#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Captures a project rasterised and path traced, for comparison: each
# project it holds is run three times on lavapipe at a fixed step per frame,
# rasterised as it ships, and path traced (--path-trace) through the
# software hierarchy and through the hardware ray-tracing scene
# (--path-trace-traversal), the last frame's screenshot of each kept. The
# two traced images must agree within the thresholds below, as both
# traversals trace the same image; the rasterised image is scored against
# the traced one with the engine's compare_capture.py metric mode and its
# scores printed beside them, the reference's verdict on the real-time
# render, which fails nothing. A run that fails, or whose log does not show
# the traversal it was asked for, fails the check.
#
# Usage: scripts/check_path_traced_capture.sh [options] [project...]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the captures and the logs go (default: build-logs/path-traced-capture)
#   --samples <n>     paths each pixel accumulates, one a frame (default: 128)
#   project...        the projects to capture (default: cornell_box)
#   -h, --help        print this help
#
# Runs under the Khronos validation layer, so a validation message fails
# the run. Needs: python3, xvfb-run, the Vulkan loader, the validation
# layer and Mesa's lavapipe, which has ray queries.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# The two traversals trace the same paths through the same triangles, so
# their images must agree closely: on lavapipe they are the same bytes, and
# on hardware whose intersections differ in their last bits they stay far
# above these.
min_psnr=30
min_ssim=0.9

runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/path-traced-capture
samples=128
projects=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --runner) runner=$2; shift 2 ;;
        --scripts) scripts=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        --samples) samples=$2; shift 2 ;;
        -h|--help) sed -n '5,29p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "unknown option: $1" >&2; exit 2 ;;
        *) projects+=("$1"); shift ;;
    esac
done
[[ ${#projects[@]} -gt 0 ]] || projects=(cornell_box)
mkdir -p "$out"

export VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-/usr/share/vulkan/icd.d/lvp_icd.json}
export VK_INSTANCE_LAYERS=${VK_INSTANCE_LAYERS:-VK_LAYER_KHRONOS_validation}
export ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy

frames=$((samples + 4))
failed=0
capture() {
    local project=$1 name=$2
    shift 2
    if ! xvfb-run -a "$runner" --project "projects/$project" --width 640 --height 480 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error --screenshot "$out/$project-$name.png" "$@" \
        > "$out/$project-$name.log" 2>&1; then
        echo "$project: the $name run failed (see $out/$project-$name.log)"
        return 1
    fi
}

for project in "${projects[@]}"; do
    capture "$project" raster || { failed=1; continue; }
    for traversal in software hardware; do
        capture "$project" "$traversal" --path-trace "$samples" --path-trace-traversal "$traversal" || {
            failed=1
            continue 2
        }
    done
    if ! grep -q 'through the hardware ray-tracing scene' "$out/$project-hardware.log"; then
        echo "$project: the hardware run did not trace through the hardware ray-tracing scene"
        failed=1
        continue
    fi
    echo "$project: the two traversals"
    python3 "$scripts/compare_capture.py" metric "$out/$project-software.png" "$out/$project-hardware.png" \
        --min-psnr "$min_psnr" --min-ssim "$min_ssim" || failed=1
    echo "$project: rasterised against path traced (scores only)"
    python3 "$scripts/compare_capture.py" metric "$out/$project-hardware.png" "$out/$project-raster.png" \
        --min-psnr 0 --min-ssim 0 || true
done
exit $failed
