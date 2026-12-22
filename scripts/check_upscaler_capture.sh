#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Checks that FSR 2 at its quality preset stays close to native: captures
# each project it holds twice on lavapipe, at the output resolution with
# the engine's temporal AA (graphics.upscaler taa, upscaler_quality
# native) and with FSR 2 upscaling the scene from 0.67 of the output's
# width and height (upscaler fsr2, upscaler_quality quality), and holds
# each FSR 2 screenshot to the native one with the engine's
# compare_capture.py metric mode: the luma PSNR and SSIM must reach the
# thresholds below. The mean GPU frame time of each pair (--stats-out) is
# printed side by side. A run that fails, or whose log does not show the
# upscaler it was asked for running at its scale, fails the check.
#
# The screenshot (--screenshot) is the tonemapped picture at the output
# resolution after the temporal upscaler, so both runs give a 640x360
# image of what they present, short of the UI. The clock takes a fixed
# step per frame (--frame-time), so on lavapipe a project renders the
# same frames run to run and its scores repeat; save_game's move by a
# few hundredths of a dB, as its saves load back on whichever frame
# the reads finish.
#
# Usage: scripts/check_upscaler_capture.sh [options] [project...]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples); a Release build is what
#                     CI runs, which draws no editor grid and compiles no shader at run time
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the captures, the difference images and the logs go (default:
#                     build-logs/upscaler-capture)
#   --frames <n>      frames each run renders; the screenshot is the last (default: 60, over three
#                     of FSR 2's 18-frame jitter cycles at the quality preset)
#   --shard <n>/<of>  check one shard of the default projects, as shard_projects.sh deals them out
#   project...        the projects to check (default: every project under projects/ but those
#                     excluded below)
#   -h, --help        print this help
#
# Needs: python3, xvfb-run, the Vulkan loader and Mesa's lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# The thresholds every project's FSR 2 screenshot must reach against its native one: at least 32 dB luma PSNR
# and 0.96 SSIM. Measured on lavapipe at 60 frames, the projects this check holds score 33.6 dB (hair)
# to 55.4 dB (menus) and 0.971 (terrain) to 0.999 SSIM, so the floor sits about 1.5 dB and 0.01 below the
# lowest; a black frame scores at most 22.4 dB and 0.951 against the native one in any of them but line, whose
# one-pixel lines on black leave a black frame 27.5 dB and 0.968 (FSR 2 scores 37.1 dB and 0.996 there), so an
# FSR 2 run that presents nothing, or garbage, fails. PSNR and SSIM over these mostly dark scenes are lenient past
# that: the native picture moved by one pixel scores 27.5 to 43.8 dB, and the scene stretched bilinearly from
# 0.67 with no temporal upscaler 31.9 to 47.5 dB, so the floor holds FSR 2 close to native without ranking it
# against those.
min_psnr=32
min_ssim=0.96

# Projects an image comparison does not fit, each with the reason.
declare -A excluded=(
    [gltf]="draws nothing unless ALPHAENGINE_GLTF names a model: both captures are the same black frame"
    [localization]="draws its labels in the UI, which the screenshot leaves out: both captures are the same frame"
    [mixer]="draws its label in the UI, which the screenshot leaves out: both captures are the same frame"
    [ui_clip]="draws only UI, which the screenshot leaves out: both captures are the same frame"
    [prediction]="its script fails a run that ends before the client's inputs and shots are all in, which takes \
more than the 60 frames of a capture; its smoke runs hold it at 120"
    [replication]="its script fails a run that ends before both sides have seen the players, the crates and the \
shoves, which takes more than the 60 frames of a capture, and holds its byte budget to game time, which a fixed \
frame time on lavapipe leaves far behind the real time the snapshots are sent on; its smoke runs hold it at 120"
    [materials]="its labels' small text and the specular highlights on its rows of small spheres, a pixel or two \
across at 640x360, resolve differently through FSR 2 at the quality preset than native draws them (29.3 dB, 0.970); \
scripts/check_materials_capture.sh holds every one of its views to a stored capture instead"
    [plugin]="draws the phong project's scene, which the check holds, under a UI banner the screenshot leaves out"
    [soundtrack]="draws the crate, scene_graph and lod projects' scenes in turn, which the check holds on their own"
    [instanced]="its 4,096 cubes bob and spin every frame, and the two upscalers trailing that motion differently \
dominates its score (27.3 dB, 0.957), no better than the engine's own temporal AA at the same scale scores"
    [points]="points of about 1.2 pixels on black: at the quality preset each is about 0.8 of a render pixel and \
rasterises to one, which FSR 2 resolves into a different spot than native draws, so it scores 30.1 dB and 0.969 \
with the points' own motion vectors and 31.85 dB at most with the sphere held still, a sampling limit no \
reactive mask lifts (a black frame scores 22.3 dB and 0.949)"
    [forest]="its fields of grass blades a pixel or two across, cut out by alpha test and swaying every frame \
while the camera walks the path, resolve differently through FSR 2 at the quality preset than native draws them \
(26.8 dB, 0.896), with the sky and the bare ground alike; its smoke runs hold its plant count and frame \
budget"
    [terrain_world]="its walker carries the camera 5.5 m on every frame over plants cut out by alpha test, which \
leaves a temporal upscaler no history to resolve them from (21.6 dB, 0.763), and the engine's own temporal AA at the \
same scale scores no better (22.5 dB, 0.788); its smoke runs hold its walk"
    [open_world]="its content is generated and cooked for its own runs (scripts/open_world.py), which hold its journey"
    [mass_crowd]="its ten thousand walkers, most of them a few pixels tall, step on every frame, and at 0.67 of the \
resolution neither FSR 2 (33.0 dB, 0.904) nor the engine's own temporal AA (33.5 dB, 0.924) draws them as native does"
    [global_illumination]="its dark room is lit by screen probes, which are placed at the render resolution, so at \
0.67 of it the bounced light itself differs, through FSR 2 (33.1 dB, 0.937) and through the engine's own temporal AA \
(33.8 dB, 0.941) alike, after 300 frames as after 60"
    [stress]="65,536 instances at over half a second a frame on lavapipe: its two runs alone would add more than a \
minute, for a lit scene the many_lights and showcase projects already cover"
)

runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/upscaler-capture
frames=60
shard=1/1
projects=()
while [ $# -gt 0 ]; do
    case "$1" in
        --runner) runner=$2; shift ;;
        --scripts) scripts=$2; shift ;;
        --out) out=$2; shift ;;
        --frames) frames=$2; shift ;;
        --shard) shard=$2; shift ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        -*) echo "check_upscaler_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
        *) projects+=("$1") ;;
    esac
    shift
done
if [ ! -x "$runner" ]; then
    echo "check_upscaler_capture.sh: no runner at $runner" >&2
    exit 2
fi
if [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_upscaler_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi
if [ ${#projects[@]} -eq 0 ]; then
    names=$(scripts/shard_projects.sh "$shard") || exit 2
    for name in $names; do
        if [ -n "${excluded[$name]:-}" ]; then
            echo "skipping $name: ${excluded[$name]}"
        elif [ -f "projects/$name/project.json" ]; then
            projects+=("$name")
        fi
    done
fi

rm -rf "$out"
mkdir -p "$out/native" "$out/fsr2"
failed=0
# capture <mode> <project> <expected log line> [runner arguments...]
capture() {
    local mode=$1 project=$2 expected=$3
    shift 3
    local log="$out/$mode/$project.log"
    if ! env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS= \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
        xvfb-run -a "$runner" --project "projects/$project" --width 640 --height 360 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error "$@" \
        --screenshot "$out/$mode/$project.png" --stats-out "$out/$mode/$project.jsonl" > "$log" 2>&1; then
        grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
        echo "FAIL $project ($mode): the run failed, see $log"
        failed=1
        return 1
    fi
    if ! grep -q "Rendering Engine: $expected" "$log"; then
        echo "FAIL $project ($mode): the log does not show '$expected', see $log"
        failed=1
        return 1
    fi
}

start=$SECONDS
for project in "${projects[@]}"; do
    echo "capturing $project"
    capture native "$project" "taa upscaler at render scale 1.000 (native)" \
        --upscaler taa --upscaler-quality native --render-scale 0 || continue
    capture fsr2 "$project" "fsr2 upscaler at render scale 0.670 (quality)" \
        --upscaler fsr2 --upscaler-quality quality --render-scale 0 || rm -f "$out/native/$project.png"
done
echo "ran ${#projects[@]} projects twice in $((SECONDS - start)) s"

echo "native (A) against FSR 2 at the quality preset (B), at least $min_psnr dB luma PSNR and $min_ssim SSIM:"
if ! python3 "$scripts/compare_capture.py" metric "$out/native" "$out/fsr2" \
    --min-psnr "$min_psnr" --min-ssim "$min_ssim" --diff "$out/diff"; then
    failed=1
fi
if [ "$failed" = 1 ]; then
    echo "check_upscaler_capture.sh: FAILED (captures in $out)"
    exit 1
fi
echo "check_upscaler_capture.sh: every project meets the thresholds"
