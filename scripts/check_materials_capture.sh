#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Holds the materials project's views to their stored captures: renders each
# view (scripts/demo/materials_view.lua: a Khronos sample model of one of the
# standard material's shading models, under the procedural sky, at a fixed
# camera) on lavapipe at 640x360 and compares its screenshot with
# captures/materials/<view>.png through the engine's compare_capture.py
# image mode, which fails a view where more than a share of its pixels
# differs by more than a tolerance in any channel. A run that fails, or
# whose log does not show the view it was asked for, fails the check.
#
# The clock takes a fixed step per frame (--frame-time), and the project
# keeps no temporal AA history (post.taa_feedback 0), so the frame a
# view's model spawns on, which its background load decides, does not
# change what the last frame draws: on lavapipe a view renders the same
# frames run to run. The pictures depend on the
# Mesa that renders them: the references are taken on the Mesa of the
# Linux CI runner (ubuntu-24.04), and the check prints the Mesa it runs on,
# so a difference after a runner update shows which one moved. --update
# rewrites the references from this run instead of comparing.
#
# The screenshot (--screenshot) is the tonemapped picture before the UI;
# a Release build is what the references are taken with, which draws no
# editor grid and compiles no shader at run time.
#
# Usage: scripts/check_materials_capture.sh [options] [view...]
#   --runner <file>   the showcases' runner (default: Binaries/AlphaSamples)
#   --scripts <dir>   the engine's scripts directory, which holds compare_capture.py: the build's
#                     ALPHAENGINE_SCRIPTS_DIR (default: alpha/scripts)
#   --out <dir>       where the captures, the difference images and the logs go (default:
#                     build-logs/materials-capture)
#   --frames <n>      frames each run renders; the screenshot is the last (default: 60)
#   --validation      run with the Khronos validation layer, so a validation message fails the run
#   --update          write each view's capture to captures/materials/ instead of comparing
#   view...           the views to check (default: every view materials_view.lua lists)
#   -h, --help        print this help
#
# Needs: python3, xvfb-run, the Vulkan loader and Mesa's lavapipe.

set -uo pipefail

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

# How far a view's capture may move from its reference: a pixel differs when
# any channel moves by more than the tolerance, and a view fails when more
# than the share below of its pixels differ.
tolerance=2
max_differing=0.001

references=captures/materials
runner=Binaries/AlphaSamples
scripts=alpha/scripts
out=build-logs/materials-capture
frames=60
layers=
update=0
views=()
while [ $# -gt 0 ]; do
    case "$1" in
        --runner) runner=$2; shift ;;
        --scripts) scripts=$2; shift ;;
        --out) out=$2; shift ;;
        --frames) frames=$2; shift ;;
        --validation) layers=VK_LAYER_KHRONOS_validation ;;
        --update) update=1 ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        -*) echo "check_materials_capture.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
        *) views+=("$1") ;;
    esac
    shift
done
if [ ! -x "$runner" ]; then
    echo "check_materials_capture.sh: no runner at $runner" >&2
    exit 2
fi
if [ "$update" = 0 ] && [ ! -f "$scripts/compare_capture.py" ]; then
    echo "check_materials_capture.sh: no compare_capture.py in $scripts" >&2
    exit 2
fi
if [ ${#views[@]} -eq 0 ]; then
    mapfile -t views < <(sed -n 's/.*name = "\([a-z0-9_]*\)".*/\1/p' content/scripts/demo/materials_view.lua)
fi
if [ ${#views[@]} -eq 0 ]; then
    echo "check_materials_capture.sh: no views in content/scripts/demo/materials_view.lua" >&2
    exit 2
fi

mesa=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null || true)
echo "Mesa: ${mesa:-unknown (no mesa-vulkan-drivers package)}; references taken on the ubuntu-24.04 runner's"

rm -rf "$out"
mkdir -p "$out/captures"
failed=0
start=$SECONDS
for view in "${views[@]}"; do
    echo "capturing $view"
    log="$out/$view.log"
    if ! env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json VK_INSTANCE_LAYERS="$layers" \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy ALPHAENGINE_MATERIALS_VIEW="$view" \
        xvfb-run -a "$runner" --project projects/materials --width 640 --height 360 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error --screenshot "$out/captures/$view.png" > "$log" 2>&1; then
        grep -E '\[ERR\]|\[FTL\]' "$log" | head -10
        echo "FAIL $view: the run failed, see $log"
        failed=1
        continue
    fi
    if ! grep -q "materials: view '$view'" "$log"; then
        echo "FAIL $view: the log does not show the view, see $log"
        failed=1
        rm -f "$out/captures/$view.png"
    fi
done
echo "ran ${#views[@]} views in $((SECONDS - start)) s"

if [ "$update" = 1 ]; then
    if [ "$failed" = 1 ]; then
        echo "check_materials_capture.sh: FAILED, the references are left as they were"
        exit 1
    fi
    mkdir -p "$references"
    # The runner writes its screenshots uncompressed; each reference keeps
    # the same pixels, their data deflated at level 9.
    for view in "${views[@]}"; do
        python3 - "$out/captures/$view.png" "$references/$view.png" <<'PY'
import struct, sys, zlib

data = open(sys.argv[1], "rb").read()
pos, chunks, idat = 8, [], b""
while pos < len(data):
    length, kind = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + length]
    pos += 12 + length
    if kind == b"IDAT":
        idat += body
        if not chunks or chunks[-1][0] != b"IDAT":
            chunks.append((kind, None))
    else:
        chunks.append((kind, body))
packed = zlib.compress(zlib.decompress(idat), 9)
out = [data[:8]]
for kind, body in chunks:
    body = packed if kind == b"IDAT" else body
    out.append(struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body)))
open(sys.argv[2], "wb").write(b"".join(out))
PY
    done
    echo "check_materials_capture.sh: wrote ${#views[@]} references to $references on Mesa ${mesa:-unknown}"
    exit 0
fi

mkdir -p "$out/diff"
for view in "${views[@]}"; do
    [ -f "$out/captures/$view.png" ] || continue
    if [ ! -f "$references/$view.png" ]; then
        echo "FAIL $view: no reference at $references/$view.png (take it with --update)"
        failed=1
        continue
    fi
    if ! python3 "$scripts/compare_capture.py" image "$references/$view.png" "$out/captures/$view.png" \
        --tolerance "$tolerance" --max-differing "$max_differing" --diff "$out/diff/$view.png"; then
        failed=1
    fi
done
if [ "$failed" = 1 ]; then
    echo "check_materials_capture.sh: FAILED (captures in $out)"
    exit 1
fi
echo "check_materials_capture.sh: every view matches its reference"
