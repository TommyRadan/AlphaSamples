#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Holds the streamed world's HLODs to the world they stand in for: cooks the
# streamed_world project and captures its far view
# (scripts/demo/streamed_world_far.lua: a fixed camera past the world's
# corner, no cell within the streamer's reach) twice at 640x360, once as it
# is, the two coarser levels of HLODs drawing the world, and once with the
# cooked world's grids loading every cell from there and no HLOD, and scores
# the first against the second by the engine's compare_capture.py metric
# mode. A run that fails, or whose log does not show that it drew what it was
# asked for, fails the check: no cell and both coarser levels in the first,
# every cell and no HLOD in the second.
#
# The clock takes a fixed step per frame (--frame-time) and nothing in the
# view moves, so a capture is the same run to run on one device.
#
# Usage: scripts/check_streamed_world_capture.sh [options]
#   --runner <file>   the showcases' runner, alpha_cook beside it (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the cooked project, the captures, the difference image and the logs go
#                     (default: build-logs/streamed-world-capture)
#   --backend <name>  vulkan on lavapipe, d3d12 on WARP or metal (default: vulkan)
#   --frames <n>      frames each run renders; the screenshot is the last (default: 300)
#   --validation      run with the Khronos validation layer or Direct3D 12's debug layer, so a
#                     validation message fails the run (Metal's layers are the environment's to turn on)
#   -h, --help        print this help
#
# Needs: python3, and for vulkan xvfb-run, the Vulkan loader and Mesa's
# lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# The HLODs are simplified, so the two views are close, not equal. Measured at
# 640x360 on lavapipe, on WARP and on a GTX 1080 Ti: PSNR 25.59 to 25.67 dB,
# SSIM 0.8907 to 0.8911. A broken set scores less: 23.53 dB and 0.8836 with the
# farthest block of level 2 missing, 16.07 dB with the nearest of level 1
# missing, 15.42 dB with no textures and 11.46 dB with no HLOD drawn.
min_psnr=24.5
min_ssim=0.885

runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/streamed-world-capture
backend=vulkan
frames=300
validation=0
while [ $# -gt 0 ]; do
    case "$1" in
        --runner) runner=$2; shift ;;
        --scripts) scripts=$2; shift ;;
        --out) out=$2; shift ;;
        --backend) backend=$2; shift ;;
        --frames) frames=$2; shift ;;
        --validation) validation=1 ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        *) echo "check_streamed_world_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
    esac
    shift
done
cook="$(dirname "$runner")/alpha_cook"
for tool in "$runner" "$cook"; do
    if [ ! -x "$tool" ]; then
        echo "check_streamed_world_capture.sh: no $tool" >&2
        exit 2
    fi
done
if [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_streamed_world_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi
launch=()
device_args=(--backend "$backend")
case "$backend" in
    vulkan)
        launch=(env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json)
        [ "$validation" = 1 ] && launch+=(VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation)
        launch+=(xvfb-run -a)
        ;;
    d3d12)
        device_args+=(--d3d12-adapter warp)
        [ "$validation" = 1 ] && device_args+=(--d3d12-debug-layer on)
        ;;
    metal) ;;
    *) echo "check_streamed_world_capture.sh: no backend '$backend' (vulkan, d3d12 or metal)" >&2; exit 2 ;;
esac

fail() {
    echo "check_streamed_world_capture.sh: FAILED, $1"
    exit 1
}
# capture <name> <what the view draws, a basic regular expression>: a run of the cooked project's far view.
capture() {
    local log="$out/$1.log"
    if ! SDL_AUDIO_DRIVER=dummy ALPHAENGINE_STREAMED_WORLD_VIEW=far ${launch[@]+"${launch[@]}"} "$runner" \
        --project "$out/cooked" "${device_args[@]}" --width 640 --height 360 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error --screenshot "$out/$1.png" > "$log" 2>&1; then
        grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
        fail "the run of the $1 failed, see $log"
    fi
    grep -o "streamed world: the far view draws .*" "$log"
    grep -q "streamed world: the far view draws $2" "$log" || fail "the run of the $1 drew something else, see $log"
}

rm -rf "$out"
mkdir -p "$out"
if ! "$cook" projects/streamed_world "$out/cooked" > "$out/cook.log" 2>&1; then
    fail "the project does not cook, see $out/cook.log"
fi
capture hlods '0 of [0-9]* cells, 0 cell HLODs, [1-9][0-9]* of level 1 and [1-9][0-9]* of level 2'

# The same cooked cells, every one within its grid's loading range and limit.
python3 - "$out/cooked/content/worlds/streamed_world.world.json" <<'PY' || fail "the cooked world could not be edited"
import json, sys

with open(sys.argv[1], encoding="utf-8") as file:
    world = json.load(file)
for grid in world["grids"]:
    grid["loading_range"] = 4096.0
    grid["max_loaded_cells"] = len(world["cells"])
for key in ("hlod_distance", "hlod_levels"):
    del world["streaming"][key]
del world["hlod_nodes"]
with open(sys.argv[1], "w", encoding="utf-8") as file:
    json.dump(world, file)
PY
capture cells '\([0-9]*\) of \1 cells, 0 cell HLODs, 0 of level 1 and 0 of level 2'

if ! python3 "$scripts/compare_capture.py" metric "$out/cells.png" "$out/hlods.png" \
    --min-psnr "$min_psnr" --min-ssim "$min_ssim" --diff "$out/diff.png"; then
    fail "the HLODs' view is too far from the cells' (captures in $out)"
fi
echo "check_streamed_world_capture.sh: the HLODs' view matches the cells'"
