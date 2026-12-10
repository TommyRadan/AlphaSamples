#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Holds the eye sample to its prediction and its stored capture: renders the
# eye and eye_side projects (one eyeball of the engine's eye material seen
# close up from the front and from the side, content/scenes/eye*.scene.json)
# on lavapipe at 640x360 while the gaze target rests, checks in each capture
# that the pupil lies within a few pixels of where the eye shader's
# refraction puts it (scripts/check_eye_pupil.py, which mirrors the engine's
# CPU twin, rendering_engine::eye_apparent_iris_point), and compares the
# front view's screenshot with captures/eye/eye.png through the engine's
# compare_capture.py image mode, which fails when more than a share of the
# pixels differs by more than a tolerance in any channel.
#
# The clock takes a fixed step per frame (--frame-time) and the light's
# orbit is a function of that clock, so the last frame is the same run to
# run on one Mesa; the check prints the Mesa it runs on. --update rewrites
# the reference from this run.
#
# Usage: scripts/check_eye_capture.sh [options]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the captures, the difference image and the logs go (default:
#                     build-logs/eye-capture)
#   --frames <n>      frames each run renders, at most 119 (the target rests two seconds); the
#                     screenshot is the last (default: 60)
#   --validation      run with the Khronos validation layer, so a validation message fails the run
#   --update          write the front view's capture to captures/eye/ instead of comparing
#   -h, --help        print this help
#
# Needs: python3, xvfb-run, the Vulkan loader and Mesa's lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# How far the capture may move from its reference: a pixel differs when any
# channel moves by more than the tolerance, and the check fails when more
# than the share below of the pixels differ. How far the pupil may lie from
# its prediction, in pixels.
tolerance=2
max_differing=0.002
pupil_tolerance=3

reference=captures/eye/eye.png
runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/eye-capture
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
        *) echo "check_eye_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
    esac
    shift
done
if [ ! -x "$runner" ]; then
    echo "check_eye_capture.sh: no runner at $runner" >&2
    exit 2
fi
if [ "$frames" -ge 120 ]; then
    echo "check_eye_capture.sh: --frames must stay below 120, while the target rests" >&2
    exit 2
fi
if [ "$update" = 0 ] && [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_eye_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi

mesa=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null || true)
echo "Mesa: ${mesa:-unknown (no mesa-vulkan-drivers package)}"

rm -rf "$out"
mkdir -p "$out"
failed=0
for project in eye eye_side; do
    capture="$out/$project.png"
    log="$out/$project.log"
    if ! env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS="$layers" \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
        xvfb-run -a "$runner" --project "projects/$project" --width 640 --height 360 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error --screenshot "$capture" > "$log" 2>&1; then
        grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
        echo "check_eye_capture.sh: FAILED, the $project run failed, see $log"
        exit 1
    fi
    if ! python3 scripts/check_eye_pupil.py "$capture" --scene "$project" --tolerance "$pupil_tolerance"; then
        failed=1
    fi
done

if [ "$update" = 1 ]; then
    mkdir -p "$(dirname "$reference")"
    cp "$out/eye.png" "$reference"
    echo "check_eye_capture.sh: wrote $reference on Mesa ${mesa:-unknown}"
    exit "$failed"
fi
if [ ! -f "$reference" ]; then
    echo "check_eye_capture.sh: FAILED, no reference at $reference (take it with --update)"
    exit 1
fi
if ! python3 "$scripts/compare_capture.py" image "$reference" "$out/eye.png" \
    --tolerance "$tolerance" --max-differing "$max_differing" --diff "$out/diff.png"; then
    echo "check_eye_capture.sh: FAILED, the front view moved from its reference (captures in $out)"
    failed=1
fi
if [ "$failed" != 0 ]; then
    echo "check_eye_capture.sh: FAILED (captures in $out)"
    exit 1
fi
echo "check_eye_capture.sh: the pupil lies where the refraction puts it and the capture matches its reference"
