#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Checks that the image frame generation presents between two rendered
# frames is the picture half-way between them: runs the frame_generation
# project on lavapipe at a fixed step per frame with frame generation on
# (FSR 3's frame interpolation, the engine's default generator) and
# writes the image generated before frame N (--screenshot-generated),
# then runs it again with frame generation off at half the step and
# writes the frame rendered at the time half-way between frames N - 1 and
# N, and holds the first to the second with the engine's
# compare_capture.py metric mode: the luma PSNR and SSIM must reach the
# thresholds below. The frames rendered on either side of that time
# (frames N - 1 and N of the first run) are scored against it too, and the
# generated image must score above both, so an image that repeats a
# rendered frame fails. A run that fails, a first run whose log does not
# show frame generation running or whose statistics count no more images
# presented than frames rendered, fails the check.
#
# The engine draws frame k at (k - 1) steps of game time, so at half the
# step the frame rendered at the midpoint of frames N - 1 and N is frame
# 2N - 2. The camera's pan follows the game's clock alone
# (content/scripts/frame_generation/pan.lua), so both runs see the same
# camera at the same time. The generated image is the composition the UI
# is drawn over, and the screenshot the tonemapped picture before FXAA and
# the UI; the project draws no UI, and the difference FXAA makes is far
# below the thresholds.
#
# Usage: scripts/check_frame_generation_capture.sh [options]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the captures and the logs go (default: build-logs/frame-generation-capture)
#   --frames <n>      the rendered frame N whose generated image is held (default: 30)
#   -h, --help        print this help
#
# Needs: python3, xvfb-run, the Vulkan loader and Mesa's lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# The thresholds the generated image must reach against the frame rendered at the midpoint: at least 40 dB luma
# PSNR and 0.99 SSIM. Measured on lavapipe at frame 30 of a 1/30 s step, the generated image scores 45.7 dB and
# 0.998 against it, while the frames rendered on either side score 28.3 to 28.4 dB and 0.919 to 0.920, the
# distance half a step of the pan moves the picture; the floor sits about 6 dB and 0.008 below the generated image
# and far above the neighbours, so an image that shows either rendered frame, or interpolates along the wrong
# motion, fails.
min_psnr=40
min_ssim=0.99
project=frame_generation

runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/frame-generation-capture
frames=30
while [ $# -gt 0 ]; do
    case "$1" in
        --runner) runner=$2; shift ;;
        --scripts) scripts=$2; shift ;;
        --out) out=$2; shift ;;
        --frames) frames=$2; shift ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        *) echo "check_frame_generation_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
    esac
    shift
done
if [ ! -x "$runner" ]; then
    echo "check_frame_generation_capture.sh: no runner at $runner" >&2
    exit 2
fi
if [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_frame_generation_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi
if [ "$frames" -lt 3 ]; then
    echo "check_frame_generation_capture.sh: --frames must be at least 3" >&2
    exit 2
fi

rm -rf "$out"
mkdir -p "$out/generated" "$out/midpoint" "$out/before" "$out/after"
failed=0
# run <log> <frame generation: 1 or 0> <runner arguments...>
# The project turns frame generation on; ALPHAENGINE_FRAME_GENERATION, above the project's settings, says which.
run() {
    local log=$1 generation=$2
    shift 2
    if ! env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS= \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy ALPHAENGINE_FRAME_GENERATION="$generation" \
        xvfb-run -a "$runner" --project "projects/$project" --width 640 --height 360 --fail-on-error "$@" \
        > "$log" 2>&1; then
        grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
        echo "FAIL: the run failed, see $log"
        failed=1
        return 1
    fi
}

step=0.0333333333
half_step=0.0166666667
midpoint=$((2 * frames - 2))
start=$SECONDS
echo "frame generation on, $frames frames at $step s: the image generated before frame $frames"
if run "$out/generated.log" 1 --frame-time "$step" --frames "$frames" \
    --screenshot-generated "$out/generated/$project.png" --stats-out "$out/generated.jsonl"; then
    if ! grep -q "renderer: each frame presents a generated image before its own" "$out/generated.log"; then
        echo "FAIL: the log does not show frame generation running, see $out/generated.log"
        failed=1
    fi
    if ! python3 - "$out/generated.jsonl" <<'EOF'; then
import json
import sys

last = None
with open(sys.argv[1]) as stats:
    for line in stats:
        if line.strip():
            last = json.loads(line)
counts = (last or {}).get("frame_generation") or {}
rendered = counts.get("rendered_frames", 0)
presented = counts.get("presented_frames", 0)
print(f"rendered {rendered} frames, presented {presented} images")
sys.exit(0 if presented > rendered > 0 else 1)
EOF
        echo "FAIL: the statistics count no generated image presented, see $out/generated.jsonl"
        failed=1
    fi
fi
# The rendered frames: the midpoint at half the step, and frames N - 1 and N, 2N - 3 and 2N - 1 at half the step.
for entry in "midpoint:$midpoint" "before:$((midpoint - 1))" "after:$((midpoint + 1))"; do
    name=${entry%%:*}
    frame=${entry#*:}
    echo "frame generation off, $frame frames at $half_step s: the $name frame"
    if run "$out/$name.log" 0 --frame-time "$half_step" --frames "$frame" --screenshot "$out/$name/$project.png" &&
        grep -q "renderer: each frame presents a generated image" "$out/$name.log"; then
        echo "FAIL: frame generation ran in the $name run, see $out/$name.log"
        failed=1
    fi
done
echo "ran 4 captures in $((SECONDS - start)) s"
if [ "$failed" = 1 ]; then
    echo "check_frame_generation_capture.sh: FAILED (captures in $out)"
    exit 1
fi

# metric <name>: compare_capture.py metric's line for the image under <name> against the midpoint.
metric() {
    local report
    report=$(python3 "$scripts/compare_capture.py" metric "$out/$1/$project.png" "$out/midpoint/$project.png" \
        --min-psnr 0 --min-ssim 0)
    printf '%s\n' "$report" | grep '^metric'
}
# score <name>: the luma PSNR of that line.
score() {
    metric "$1" | sed -n 's/.*luma PSNR \([0-9.]*\) dB.*/\1/p'
}
echo "the rendered frames on either side against the midpoint:"
echo "before: $(metric before)"
echo "after: $(metric after)"
echo "the generated image against the midpoint, at least $min_psnr dB luma PSNR and $min_ssim SSIM:"
if ! python3 "$scripts/compare_capture.py" metric "$out/generated/$project.png" "$out/midpoint/$project.png" \
    --min-psnr "$min_psnr" --min-ssim "$min_ssim"; then
    failed=1
fi
generated=$(score generated)
for name in before after; do
    other=$(score "$name")
    if ! python3 -c "import sys; sys.exit(0 if float('$generated') > float('$other') else 1)"; then
        echo "FAIL: the generated image ($generated dB) scores no better than the $name frame ($other dB)"
        failed=1
    fi
done
if [ "$failed" = 1 ]; then
    echo "check_frame_generation_capture.sh: FAILED (captures in $out)"
    exit 1
fi
echo "check_frame_generation_capture.sh: the generated image meets the thresholds"
