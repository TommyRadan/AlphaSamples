#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Runs, on Linux, the checks CI runs on a pull request and prints a
# pass / fail summary: the SPDX lines, clang-format, the build of the
# showcases' runner (AlphaSamples, with the cook tool alpha_cook beside
# it) and of hello_world (HelloWorld) with compiler warnings as errors,
# clang-tidy over the native code, and the headless smoke runs on
# lavapipe with validation and with synchronization validation, against
# the engine checked out at alpha/ (or --engine).
#
# By default the SPDX, format and clang-tidy steps look only at the files
# that differ from the merge base with origin/main (committed, staged,
# unstaged and untracked); --all checks every file, as CI does. clang-tidy
# checks a changed header through the translation units in its directory.
#
# Every smoke run records the shader variants it compiles, and the script
# fails on one that neither the engine's manifest nor the runner's
# (projects/showcase/variants.json) lists: what a Release build, which
# compiles no shader at run time, would fail on.
#
# Usage: scripts/check.sh [options]
#   --all            check every file, not only the changed ones
#   --base <ref>     compare against <ref> instead of origin/main
#   --fix            reformat with clang-format instead of failing on a diff
#   --preset <name>  configure / build preset from CMakePresets.json (default: debug)
#   --frames <n>     smoke-run length in frames on the default project (default: 300, as in CI);
#                    hello_world runs for 120
#   --demos          also smoke-run every project under projects/ besides the default one,
#                    with validation and with synchronization validation, for 120 frames, and
#                    the cooked crate (loose and archived), streaming, lod, soundtrack, navigation, talking_head,
#                    streamed_world, terrain_world, open_world (generated first, the 4 by 4 km around its
#                    journey's end) and dlc projects (dlc without its bonus chunk, with it and with it moved in
#                    while it runs), the streamed world's HLODs held to its cells from afar
#                    (scripts/check_streamed_world_capture.sh) and the navigation demo's baked mesh held to its
#                    scene, as in CI
#   --release        also build the release preset and smoke-run the default project (with --demos,
#                    every project, open_world as the whole 16 by 16 km) without the validation layer,
#                    failing a run that loads the shader compiler, and run the capture check of FSR 2 against native
#                    (scripts/check_upscaler_capture.sh) and of frame generation against the midpoint
#                    (scripts/check_frame_generation_capture.sh), as CI's release smoke job does; Binaries/
#                    then holds the Release AlphaSamples
#   --capture <dir>  also write a reproducible capture into <dir>: a screenshot and the
#                    per-frame statistics of each project run (AlphaSamples.* for the default,
#                    <project>.* for the rest), at a fixed 1/60 s frame time; compare two with
#                    the engine's compare_capture.py dir <a> <b> (in the directory the build's
#                    ALPHAENGINE_SCRIPTS_DIR names)
#   --engine <dir>   build against the engine checkout <dir> instead of the submodule alpha/
#                    (ALPHAENGINE_DIR), as the engine's own checks run the samples
#   --no-tidy        skip clang-tidy
#   --no-smoke       skip the smoke runs
#   --no-build       skip the build and every step that needs it
#   -h, --help       print this help
#
# Needs: cmake, ninja, gcc / clang 18, clang-format-18, clang-tidy-18
# (run-clang-tidy-18), python3, xvfb-run, the Vulkan loader, Mesa's
# lavapipe and the Khronos validation layer (see CLAUDE.md for the package
# names), and the engine's submodule checked out (git submodule update
# --init).

set -uo pipefail

repo_root=$(git rev-parse --show-toplevel)
cd "$repo_root"

all=0
base=origin/main
fix=0
preset=debug
frames=300
demos=0
demo_frames=120
release=0
capture_dir=""
engine_dir=alpha
run_tidy=1
run_smoke=1
run_build=1

while [ $# -gt 0 ]; do
    case "$1" in
        --all) all=1 ;;
        --base) base=$2; shift ;;
        --fix) fix=1 ;;
        --preset) preset=$2; shift ;;
        --frames) frames=$2; shift ;;
        --demos) demos=1 ;;
        --release) release=1 ;;
        --capture) capture_dir=$2; shift ;;
        --engine) engine_dir=$2; shift ;;
        --no-tidy) run_tidy=0 ;;
        --no-smoke) run_smoke=0 ;;
        --no-build) run_build=0 ;;
        -h | --help) awk 'NR > 4 && /^#/ { sub(/^# ?/, ""); print; next } NR > 4 { exit }' "$0"; exit 0 ;;
        *) echo "check.sh: unknown option '$1' (see --help)" >&2; exit 2 ;;
    esac
    shift
done

if [ ! -f "$engine_dir/CMakeLists.txt" ]; then
    if [ "$engine_dir" = alpha ]; then
        echo "check.sh: the engine's submodule is not checked out; run git submodule update --init" >&2
    else
        echo "check.sh: no engine at $engine_dir" >&2
    fi
    exit 2
fi
engine_dir=$(cd "$engine_dir" && pwd)
engine_args=(-DALPHAENGINE_DIR="$engine_dir")
case $capture_dir in
    "" | /*) ;;
    *) capture_dir="$repo_root/$capture_dir" ;;
esac

source_dirs=(src hello_world/src plugins)
spdx_paths=(src hello_world plugins scripts .claude/hooks CMakeLists.txt .github/workflows)
log_dir="$repo_root/build-logs"
mkdir -p "$log_dir"

# A preset's build directory: "build" for debug, "build-<preset>" for the rest (see CMakePresets.json).
# Every preset links the runner to the same Binaries/AlphaSamples, which a build directory's own record
# counts as up to date after another preset has written it: remove it, so each build links its own.
runner_output=Binaries/AlphaSamples
build_dir_for() { if [ "$1" = debug ]; then echo build; else echo "build-$1"; fi; }
build_dir=$(build_dir_for "$preset")

launcher_args=()
if command -v ccache > /dev/null; then
    launcher_args=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi

summary=()
failed=0
record() { # name status [detail]
    summary+=("$(printf '%-34s %-5s %s' "$1" "$2" "${3:-}")")
    if [ "$2" = FAIL ]; then failed=1; fi
}
section() { printf '\n==== %s ====\n' "$1"; }

# The files this run looks at, repository-relative; the engine's submodule is not among them.
changed_files() {
    if [ "$all" = 1 ]; then
        git ls-files
        return
    fi
    local merge_base
    if ! merge_base=$(git merge-base HEAD "$base" 2> /dev/null); then
        echo "check.sh: cannot find the merge base with '$base'; checking every file" >&2
        git ls-files
        return
    fi
    { git diff --name-only --diff-filter=ACMR "$merge_base"; git ls-files --others --exclude-standard; } | sort -u
}
mapfile -t files < <(changed_files | while read -r f; do [ -f "$f" ] && echo "$f"; done)

in_dirs() { # path dir...
    local path=$1; shift
    for dir in "$@"; do
        case "$path" in "$dir" | "$dir"/*) return 0 ;; esac
    done
    return 1
}

# ---- SPDX lines ---------------------------------------------------------
section "SPDX licence lines"
spdx_failed=0
spdx_count=0
for f in "${files[@]}"; do
    in_dirs "$f" "${spdx_paths[@]}" || continue
    [[ "$f" =~ (\.(cpp|hpp|h|c|cmake|ps1|yml|sh|py)|CMakeLists\.txt)$ ]] || continue
    spdx_count=$((spdx_count + 1))
    line=1
    head -1 "$f" | grep -q '^#!' && line=2
    if ! sed -n "${line}p" "$f" | grep -q 'SPDX-License-Identifier: MIT'; then
        echo "missing SPDX line: $f"
        spdx_failed=1
    fi
done
if [ "$spdx_failed" = 1 ]; then record "SPDX lines" FAIL "$spdx_count files"; else record "SPDX lines" pass "$spdx_count files"; fi

# ---- clang-format -------------------------------------------------------
section "clang-format"
format_files=()
for f in "${files[@]}"; do
    in_dirs "$f" "${source_dirs[@]}" && [[ "$f" =~ \.(cpp|hpp)$ ]] && format_files+=("$f")
done
if [ ${#format_files[@]} -eq 0 ]; then
    record "clang-format" skip "no C++ files"
elif [ "$fix" = 1 ]; then
    clang-format-18 --style=file -i "${format_files[@]}" && record "clang-format" pass "fixed ${#format_files[@]} files" || record "clang-format" FAIL
elif clang-format-18 --style=file --dry-run -Werror "${format_files[@]}"; then
    record "clang-format" pass "${#format_files[@]} files"
else
    record "clang-format" FAIL "rerun with --fix"
fi

# ---- build --------------------------------------------------------------
built=0
if [ "$run_build" = 1 ]; then
    section "configure and build ($preset)"
    targets=(AlphaSamples HelloWorld)
    if cmake --preset "$preset" "${launcher_args[@]}" "${engine_args[@]}" -DALPHAENGINE_WARNINGS_AS_ERRORS=ON > "$log_dir/configure-$preset.log" 2>&1; then
        rm -f "$runner_output"
        if cmake --build "$build_dir" --target "${targets[@]}" 2>&1 | tee "$log_dir/build-$preset.log" | grep -E 'error|warning:|FAILED' | head -40; [ "${PIPESTATUS[0]}" = 0 ]; then
            record "build ($preset)" pass "${targets[*]}"
            built=1
        else
            record "build ($preset)" FAIL "see build-logs/build-$preset.log"
        fi
    else
        tail -20 "$log_dir/configure-$preset.log"
        record "configure ($preset)" FAIL "see build-logs/configure-$preset.log"
    fi
else
    record "build" skip "--no-build"
fi

# ---- clang-tidy ---------------------------------------------------------
if [ "$run_tidy" = 1 ]; then
    section "clang-tidy"
    tidy_sources=()
    for f in "${files[@]}"; do
        in_dirs "$f" "${source_dirs[@]}" || continue
        case "$f" in
            *.cpp) tidy_sources+=("$repo_root/$f") ;;
            *.hpp | *.h)
                for cpp in "$(dirname "$f")"/*.cpp; do [ -f "$cpp" ] && tidy_sources+=("$repo_root/$cpp"); done ;;
        esac
    done
    source_pattern=$(IFS='|'; echo "${source_dirs[*]}")
    if [ "$all" = 1 ]; then
        tidy_pattern="$repo_root/($source_pattern)/"
    elif [ ${#tidy_sources[@]} -gt 0 ]; then
        tidy_pattern=$(printf '%s\n' "${tidy_sources[@]}" | sort -u | sed 's/[.[\*^$()+?{|]/\\&/g' | paste -sd '|')
    else
        tidy_pattern=""
    fi
    if [ -z "$tidy_pattern" ]; then
        record "clang-tidy" skip "no C++ files"
    elif ! cmake --preset tidy "${engine_args[@]}" > "$log_dir/configure-tidy.log" 2>&1; then
        record "clang-tidy" FAIL "configure failed: build-logs/configure-tidy.log"
    else
        run-clang-tidy-18 -p build-tidy -quiet "$tidy_pattern" > "$log_dir/tidy.log" 2>&1
        tidy_exit=$?
        warnings=$(grep -E "^$repo_root/($source_pattern)/.*(warning|error):" "$log_dir/tidy.log" | sort -u)
        if [ "$tidy_exit" != 0 ] || [ -n "$warnings" ]; then
            echo "$warnings" | head -40
            record "clang-tidy" FAIL "see build-logs/tidy.log"
        else
            record "clang-tidy" pass
        fi
    fi
else
    record "clang-tidy" skip "--no-tidy"
fi

# ---- smoke runs ---------------------------------------------------------
# The projects --demos adds: every directory under projects/ but the default one, showcase, which the build writes
# beside the executable as the project.json AlphaSamples runs with no --project, and open_world, whose content is
# generated and which runs cooked alone (open_world, below).
demo_projects=()
if [ "$demos" = 1 ]; then
    for dir in projects/*/; do
        name=$(basename "$dir")
        case $name in showcase | open_world) continue ;; esac
        [ ! -f "$dir/project.json" ] || demo_projects+=("$name")
    done
fi
binary=./Binaries/AlphaSamples
# hello_world's executable, beside the project.json it runs with no --project.
hello_binary="./$build_dir/hello_world/HelloWorld"
# Every smoke run records the shader variants it compiles here, which the check below holds to the manifests a
# Release build precompiles: the engine's and the runner's projects/showcase/variants.json.
shader_variants="$log_dir/shader-variants.jsonl"
# The navigation demo's baked mesh, which --demos holds to what a bake of its scene writes.
navmesh="$repo_root/content/navmesh/navigation.navmesh"
# The engine's scripts a game's checks run (record_shader_variants.py), in the directory the build names.
engine_scripts=$(sed -n 's/^ALPHAENGINE_SCRIPTS_DIR:INTERNAL=//p' "$build_dir/CMakeCache.txt" 2>/dev/null || true)
rm -f "$shader_variants"
smoke() { # name log frames [project name, or an absolute project directory] -- [extra env...]
    local name=$1 log=$2 run_frames=$3 project_args=()
    shift 3
    if [ "${1:-}" != -- ]; then
        case $1 in
            /*) project_args=(--project "$1") ;;
            *) project_args=(--project "projects/$1") ;;
        esac
        shift
    fi
    shift
    if env VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation ALPHAENGINE_SHADER_VARIANTS_OUT="$shader_variants" "$@" \
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
        xvfb-run -a "$binary" "${project_args[@]}" --width 640 --height 360 --frames "$run_frames" \
        --fail-on-error > "$log" 2>&1; then
        record "$name" pass "$run_frames frames"
    else
        grep -E '\[ERR\]|\[FTL\]|Validation' "$log" | head -20
        record "$name" FAIL "see ${log#"$repo_root"/}"
    fi
}
# cook <name> <project> <output> [--archive]: alpha_cook a project's content into <output>.
cook() {
    local name=$1 project=$2 output=$3
    shift 3
    rm -rf "$output"
    ./Binaries/alpha_cook "$@" "projects/$project" "$output" > "$log_dir/cook-$name.log" 2>&1
}
# open_world <name> <log> [argument of open_world.py run...] -- [extra env...]: run the cooked open world's journey,
# which checks itself, with the last 600 m of its drive.
open_world() {
    local name=$1 log=$2 run_args=()
    shift 2
    while [ "$1" != -- ]; do
        run_args+=("$1")
        shift
    done
    shift
    if env VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation ALPHAENGINE_SHADER_VARIANTS_OUT="$shader_variants" "$@" \
        VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
        ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
        xvfb-run -a python3 scripts/open_world.py run --runner "$binary" --drive 600 --log "$log" "${run_args[@]}" \
        > "$log.summary" 2>&1; then
        record "$name" pass "the journey's checks passed"
    else
        tail -20 "$log.summary"
        record "$name" FAIL "see ${log#"$repo_root"/}"
    fi
}
# cook_open_world <name> <log> [--part]: generate the open world, or only the part of it around its journey's end, held
# to the committed digest, and cook it into an archive.
cook_open_world() {
    local name=$1 log=$2
    shift 2
    if python3 scripts/open_world.py generate "$@" > "$log.summary" 2>&1 \
        && python3 scripts/open_world.py cook --cook ./Binaries/alpha_cook --log "$log" >> "$log.summary" 2>&1; then
        record "$name" pass "$(tail -1 "$log.summary")"
    else
        tail -20 "$log.summary"
        record "$name" FAIL "see ${log#"$repo_root"/}.summary"
        return 1
    fi
}
if [ "$run_smoke" = 1 ] && [ "$built" = 1 ]; then
    section "smoke runs"
    sync_validation=VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT
    smoke "smoke" "$log_dir/smoke.log" "$frames" --
    smoke "smoke (sync validation)" "$log_dir/smoke-sync.log" "$frames" -- "$sync_validation"
    # Lavapipe has a single queue: the async compute passes forced to run as async work on it check the cross-queue
    # synchronisation the frame graph sets up.
    smoke "smoke (async compute, sync)" "$log_dir/smoke-async.log" "$demo_frames" -- \
        "$sync_validation" ALPHAENGINE_ASYNC_COMPUTE=on
    binary=$hello_binary smoke "smoke hello_world" "$log_dir/smoke-hello_world.log" "$demo_frames" --
    binary=$hello_binary smoke "smoke hello_world (sync)" "$log_dir/smoke-hello_world-sync.log" "$demo_frames" -- \
        "$sync_validation"
    for project in "${demo_projects[@]}"; do
        smoke "smoke $project" "$log_dir/smoke-$project.log" "$demo_frames" "$project" --
        smoke "smoke $project (sync)" "$log_dir/smoke-$project-sync.log" "$demo_frames" "$project" -- \
            "$sync_validation"
    done
    # The mixer demo logs once its music has ducked under the dialogue; a run in which it never does fails.
    if [ -f "$log_dir/smoke-mixer.log" ] && ! grep -q 'mixer demo: the music ducked' "$log_dir/smoke-mixer.log"; then
        record "smoke mixer" FAIL "the music never ducked under the dialogue"
    fi
    # The crowd demo logs once it has counted its animators' updates with and without the update LOD; a run in which
    # it never does fails.
    if [ -f "$log_dir/smoke-crowd.log" ] && ! grep -q "crowd: the .* animators advanced" "$log_dir/smoke-crowd.log"; then
        record "smoke crowd" FAIL "the crowd's animators were never counted"
    fi
    # The HRTF demo logs once the mixer's head model has placed its speaker; a run in which it never does fails.
    if [ -f "$log_dir/smoke-hrtf.log" ] &&
        ! grep -q 'hrtf demo: the head model placed the speaker' "$log_dir/smoke-hrtf.log"; then
        record "smoke hrtf" FAIL "the head model never placed the speaker"
    fi
    if [ "$demos" = 1 ]; then
        # The cooked build: the crate project, whose scene draws a glTF model with a PNG texture, cooked into content
        # that holds neither, and run from it. A terrain's heightmap and splat map are PNG files the cook ships as
        # they are, so they are not source images.
        cooked_dir="$repo_root/$build_dir/cooked-crate"
        if cook crate crate "$cooked_dir"; then
            sources=$(find "$cooked_dir" -type f \( -name '*.gltf' -o -name '*.glb' -o -name '*.bin' -o -name '*.png' \) \
                -not -name '*.heightmap.png' -not -name '*.splatmap.png')
            if [ -z "$sources" ]; then
                record "cook crate" pass "no source model or image in the output"
                smoke "smoke cooked crate" "$log_dir/smoke-cooked-crate.log" "$demo_frames" "$cooked_dir" --
            else
                record "cook crate" FAIL "source files in the output: $sources"
            fi
        else
            record "cook crate" FAIL "see ${log_dir#"$repo_root"/}/cook-crate.log"
        fi
        # The same cook packed into an archive, which the engine mounts as its content root.
        archived_dir="$repo_root/$build_dir/cooked-crate-archive"
        if cook crate-archive crate "$archived_dir" --archive && [ -f "$archived_dir/content.apak" ] \
            && [ ! -e "$archived_dir/content" ]; then
            record "cook crate (archive)" pass "content.apak only"
            smoke "smoke cooked crate (archive)" "$log_dir/smoke-cooked-crate-archive.log" "$demo_frames" \
                "$archived_dir" --
        else
            record "cook crate (archive)" FAIL "see ${log_dir#"$repo_root"/}/cook-crate-archive.log"
        fi
        # The streaming demo cooked, so its textures stream within the project's budget.
        streaming_dir="$repo_root/$build_dir/cooked-streaming"
        if cook streaming streaming "$streaming_dir" --archive; then
            record "cook streaming" pass "content.apak"
            smoke "smoke cooked streaming" "$log_dir/smoke-cooked-streaming.log" "$demo_frames" "$streaming_dir" --
            smoke "smoke cooked streaming (sync)" "$log_dir/smoke-cooked-streaming-sync.log" "$demo_frames" \
                "$streaming_dir" -- "$sync_validation"
        else
            record "cook streaming" FAIL "see ${log_dir#"$repo_root"/}/cook-streaming.log"
        fi
        # The level-of-detail demo cooked, so its meshes carry the levels the cook builds.
        lod_dir="$repo_root/$build_dir/cooked-lod"
        if cook lod lod "$lod_dir" --archive; then
            record "cook lod" pass "content.apak"
            smoke "smoke cooked lod" "$log_dir/smoke-cooked-lod.log" "$demo_frames" "$lod_dir" --
        else
            record "cook lod" FAIL "see ${log_dir#"$repo_root"/}/cook-lod.log"
        fi
        # The soundtrack demo cooked into an archive: its music encoded as Opus, streamed from the archive while
        # levels load beside it. The cook counts a clip it took from the derived data cache too; that the archive's
        # music is Opus shows in the run, which logs the codec it streams.
        soundtrack_dir="$repo_root/$build_dir/cooked-soundtrack"
        if cook soundtrack soundtrack "$soundtrack_dir" --archive \
            && [ -f "$soundtrack_dir/content.apak" ] && [ ! -e "$soundtrack_dir/content" ] \
            && grep -qE ' [1-9][0-9]* encoded audio clips' "$log_dir/cook-soundtrack.log"; then
            record "cook soundtrack" pass "the music encoded, in content.apak"
            smoke "smoke cooked soundtrack" "$log_dir/smoke-cooked-soundtrack.log" "$frames" "$soundtrack_dir" --
            if ! grep -q "'audio/soundtrack.ogg' streams (Opus" "$log_dir/smoke-cooked-soundtrack.log"; then
                record "smoke cooked soundtrack" FAIL "the music did not stream as Opus"
            fi
        else
            record "cook soundtrack" FAIL "see ${log_dir#"$repo_root"/}/cook-soundtrack.log"
        fi
        # The navigation demo's baked mesh: a bake of its scene now writes the same bytes (10 frames, before its
        # director shuts the door), its smoke runs took every tile from it, and its cooked build loads it from the
        # cooked file.
        if env VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ALPHAENGINE_GRAPHICS_BACKEND=vulkan \
            SDL_AUDIO_DRIVER=dummy xvfb-run -a "$binary" --project projects/navigation --width 640 --height 360 \
            --frames 10 --fail-on-error --bake-navmesh "$navmesh" --bake-navmesh-check \
            > "$log_dir/bake-navmesh-check.log" 2>&1; then
            record "baked navmesh check" pass "${navmesh#"$repo_root"/} is up to date"
        else
            record "baked navmesh check" FAIL "bake it again: see ${log_dir#"$repo_root"/}/bake-navmesh-check.log"
        fi
        if grep -q "is out of date" "$log_dir/smoke-navigation.log" "$log_dir/smoke-navigation-sync.log"; then
            record "smoke navigation" FAIL "the baked mesh did not match the scene"
        fi
        navigation_dir="$repo_root/$build_dir/cooked-navigation"
        if cook navigation navigation "$navigation_dir" --archive \
            && grep -q '1 navigation meshes' "$log_dir/cook-navigation.log"; then
            record "cook navigation" pass "the baked mesh, in content.apak"
            smoke "smoke cooked navigation" "$log_dir/smoke-cooked-navigation.log" "$demo_frames" "$navigation_dir" --
            if grep -q "is out of date" "$log_dir/smoke-cooked-navigation.log" \
                || ! grep -q "of them baked" "$log_dir/smoke-cooked-navigation.log"; then
                record "smoke cooked navigation" FAIL "the cooked build did not load the baked mesh"
            fi
        else
            record "cook navigation" FAIL "see ${log_dir#"$repo_root"/}/cook-navigation.log"
        fi
        # The talking head cooked into an archive: its lines given viseme tracks, which its faces play in place of
        # the estimate the loose run makes from their voices.
        talking_dir="$repo_root/$build_dir/cooked-talking-head"
        if cook talking-head talking_head "$talking_dir" --archive \
            && grep -qE ' [1-9][0-9]* viseme tracks' "$log_dir/cook-talking-head.log"; then
            record "cook talking head" pass "the lines' viseme tracks, in content.apak"
            smoke "smoke cooked talking head" "$log_dir/smoke-cooked-talking-head.log" "$frames" "$talking_dir" --
            if ! grep -q 'from its track' "$log_dir/smoke-cooked-talking-head.log"; then
                record "smoke cooked talking head" FAIL "the faces did not play the cooked tracks"
            fi
        else
            record "cook talking head" FAIL "see ${log_dir#"$repo_root"/}/cook-talking-head.log"
        fi
    fi
    if [ "$demos" = 1 ]; then
        # The accessibility demo checks the engine's accessibility tree of its menu as it walks the focus.
        if ! grep -q "accessibility demo: the tree's checks passed" "$log_dir/smoke-accessibility.log"; then
            record "smoke accessibility" FAIL "the accessibility tree's checks did not pass"
        fi
        # Run again writing what a screen reader would be told: the focus's moves announced by the engine and the
        # subtitles setting's change by the script.
        accessibility_log="$(mktemp -d)/accessibility.log"
        smoke "smoke accessibility (screen reader log)" "$log_dir/smoke-accessibility-reader.log" "$demo_frames" \
            accessibility -- ALPHAENGINE_ACCESSIBILITY_LOG="$accessibility_log"
        if ! grep -q "add button 'Play'" "$accessibility_log" \
            || ! grep -q "announce polite: Play, button" "$accessibility_log" \
            || ! grep -q "announce polite: Subtitles on" "$accessibility_log"; then
            record "smoke accessibility (screen reader log)" FAIL "the reader was not told the menu, the focus and \
the subtitles' change"
        fi
        # The streamed world demo checks its walk itself; loose, it streams its cells, and cooked into an archive,
        # the cells out of reach draw the HLODs the cook built for them, counted in the manifest of what it released,
        # as its summary counts every project's worlds.
        if ! grep -q "streamed world: the walk's checks passed" "$log_dir/smoke-streamed_world.log"; then
            record "smoke streamed_world" FAIL "the walk's checks did not pass"
        fi
        if ! grep -q "streamed world: the data layers' checks passed" "$log_dir/smoke-streamed_world.log"; then
            record "smoke streamed_world" FAIL "the data layers' checks did not pass"
        fi
        streamed_dir="$repo_root/$build_dir/cooked-streamed_world"
        if cook streamed_world streamed_world "$streamed_dir" --archive \
            && [ "$(grep -c '"worlds/streamed_world\.hlod/.*\.scene\.json"' \
                "$streamed_dir/release_manifest.json")" = 179 ]; then
            record "cook streamed_world" pass "179 cell HLODs, in content.apak"
            smoke "smoke cooked streamed_world" "$log_dir/smoke-cooked-streamed_world.log" "$demo_frames" \
                "$streamed_dir" --
            if ! grep -q "streamed world: the walk's checks passed.*at most [1-9][0-9]* HLODs drawn" \
                "$log_dir/smoke-cooked-streamed_world.log"; then
                record "smoke cooked streamed_world" FAIL "the walk's checks did not pass, or no HLOD was drawn"
            fi
            if ! grep -q "streamed world: the data layers' checks passed" "$log_dir/smoke-cooked-streamed_world.log"; then
                record "smoke cooked streamed_world" FAIL "the data layers' checks did not pass"
            fi
        else
            record "cook streamed_world" FAIL "see ${log_dir#"$repo_root"/}/cook-streamed_world.log"
        fi
        # From afar, the two coarser levels of its HLODs draw what every cell loaded does.
        if scripts/check_streamed_world_capture.sh --runner "$binary" --scripts "$engine_scripts" --validation \
            --out "$log_dir/streamed-world-capture" > "$log_dir/streamed-world-capture.log" 2>&1; then
            record "streamed world capture check" pass "two levels of HLODs within the thresholds of the cells"
        else
            grep -E 'FAILED|BELOW|\[ERR\]' "$log_dir/streamed-world-capture.log" | head -20
            record "streamed world capture check" FAIL "see build-logs/streamed-world-capture.log"
        fi
        # The terrain world demo checks its walk across the terrain's tiles and its courier's journey along the road
        # itself; loose, it partitions the terrain into its tiles as it starts, and cooked into an archive it streams
        # the tiles the cook cut. The cooked run steps the clock a tenth of a second a frame, so the courier's journey,
        # which takes game time, ends within its frames however fast they run.
        if ! grep -q "terrain world: the walk's checks passed" "$log_dir/smoke-terrain_world.log"; then
            record "smoke terrain_world" FAIL "the walk's checks did not pass"
        fi
        terrain_dir="$repo_root/$build_dir/cooked-terrain_world"
        if cook terrain_world terrain_world "$terrain_dir" --archive && [ -f "$terrain_dir/content.apak" ]; then
            record "cook terrain_world" pass "in content.apak"
            smoke "smoke cooked terrain_world" "$log_dir/smoke-cooked-terrain_world.log" "$frames" "$terrain_dir" -- \
                ALPHAENGINE_FRAME_TIME=0.1
            if ! grep -q "terrain world: the walk's checks passed" "$log_dir/smoke-cooked-terrain_world.log" ||
                ! grep -q "terrain world: the courier's checks passed" "$log_dir/smoke-cooked-terrain_world.log"; then
                record "smoke cooked terrain_world" FAIL "the walk's or the courier's checks did not pass"
            fi
        else
            record "cook terrain_world" FAIL "see ${log_dir#"$repo_root"/}/cook-terrain_world.log"
        fi
        # The open world, too large to commit: its generator writes its content into the build tree. A Debug alpha_cook
        # takes two minutes over this part and would take about half an hour over the whole of it.
        # Synchronization validation runs beside the layer's core checks, so one run is held to both.
        if cook_open_world "cook open_world (part)" "$log_dir/cook-open_world.log" --part; then
            open_world "smoke cooked open_world (sync)" "$log_dir/smoke-cooked-open_world.log" --sync --
        fi
        # The dlc demo cooked: its bonus chunk is downloadable content, cooked beside the game's as
        # content.bonus.apak. The game runs without it (the door stays shut), with it (the door opens onto the bonus
        # level) and with it moved in while it runs (the director mounts it then, and the door opens).
        dlc_dir="$repo_root/$build_dir/cooked-dlc"
        dlc_pack="$repo_root/$build_dir/cooked-dlc-bonus.apak"
        if cook dlc dlc "$dlc_dir" --archive && [ -f "$dlc_dir/content.apak" ] \
            && [ -f "$dlc_dir/content.bonus.apak" ]; then
            record "cook dlc" pass "content.apak and content.bonus.apak"
            mv "$dlc_dir/content.bonus.apak" "$dlc_pack"
            smoke "smoke cooked dlc (without)" "$log_dir/smoke-cooked-dlc-without.log" "$demo_frames" "$dlc_dir" --
            if ! grep -q 'dlc: the door is shut' "$log_dir/smoke-cooked-dlc-without.log" \
                || grep -q 'dlc: the door is open' "$log_dir/smoke-cooked-dlc-without.log"; then
                record "smoke cooked dlc (without)" FAIL "the door did not stay shut without the bonus chunk"
            fi
            cp "$dlc_pack" "$dlc_dir/content.bonus.apak"
            smoke "smoke cooked dlc (with)" "$log_dir/smoke-cooked-dlc-with.log" "$demo_frames" "$dlc_dir" --
            if ! grep -q 'dlc: the door is open onto the bonus level' "$log_dir/smoke-cooked-dlc-with.log"; then
                record "smoke cooked dlc (with)" FAIL "the door did not open with the bonus chunk installed"
            fi
            # Moved in once the game has shut the door, under a name the engine does not look for until it is whole.
            rm "$dlc_dir/content.bonus.apak"
            dlc_log="$log_dir/smoke-cooked-dlc-while-running.log"
            env VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation ALPHAENGINE_SHADER_VARIANTS_OUT="$shader_variants" \
                VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ALPHAENGINE_GRAPHICS_BACKEND=vulkan \
                SDL_AUDIO_DRIVER=dummy xvfb-run -a "$binary" --project "$dlc_dir" --width 640 --height 360 \
                --frames 600 --fail-on-error > "$dlc_log" 2>&1 &
            dlc_run=$!
            for _ in $(seq 600); do
                grep -q 'dlc: the door is shut' "$dlc_log" 2> /dev/null && break
                sleep 0.2
            done
            cp "$dlc_pack" "$dlc_dir/content.bonus.apak.part"
            mv "$dlc_dir/content.bonus.apak.part" "$dlc_dir/content.bonus.apak"
            if wait "$dlc_run" && grep -q 'dlc: the door is shut' "$dlc_log" \
                && grep -q "content: mounted the chunk 'bonus'" "$dlc_log" \
                && grep -q 'dlc: the door is open onto the bonus level' "$dlc_log"; then
                record "smoke cooked dlc (while running)" pass "mounted, and the door opened"
            else
                grep -E '\[ERR\]|\[FTL\]|Validation' "$dlc_log" | head -20
                record "smoke cooked dlc (while running)" FAIL "see ${dlc_log#"$repo_root"/}"
            fi
        else
            record "cook dlc" FAIL "see ${log_dir#"$repo_root"/}/cook-dlc.log"
        fi
    fi
    # A variant these runs compiled that neither manifest lists is one a Release build fails on.
    if [ ! -s "$shader_variants" ]; then
        record "shader variants" pass "the runs compiled no shader"
    elif [ -z "$engine_scripts" ]; then
        record "shader variants" FAIL "the build names no ALPHAENGINE_SCRIPTS_DIR (see $build_dir/CMakeCache.txt)"
    elif python3 "$engine_scripts/record_shader_variants.py" --check --game projects/showcase "$shader_variants" \
        > "$log_dir/shader-variants.log" 2>&1; then
        record "shader variants" pass "every variant the runs compiled is listed"
    else
        head -20 "$log_dir/shader-variants.log"
        record "shader variants" FAIL \
            "run $engine_scripts/record_shader_variants.py --game projects/showcase ${shader_variants#"$repo_root"/}"
    fi
elif [ "$run_smoke" = 1 ]; then
    record "smoke" skip "nothing built"
fi

# ---- capture ------------------------------------------------------------
capture() { # name [project name]
    local name=$1 project_args=()
    [ $# -gt 1 ] && project_args=(--project "projects/$2")
    if VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ALPHAENGINE_GRAPHICS_BACKEND=vulkan SDL_AUDIO_DRIVER=dummy \
        xvfb-run -a "$binary" "${project_args[@]}" --width 640 --height 360 --frames "$frames" \
        --frame-time 0.0166667 --fail-on-error \
        --screenshot "$capture_dir/$name.png" --stats-out "$capture_dir/$name.jsonl" > "$log_dir/capture-$name.log" 2>&1; then
        record "capture $name" pass "${capture_dir%/}/$name.{png,jsonl}"
    else
        grep -E '\[ERR\]|\[FTL\]' "$log_dir/capture-$name.log" | head -10
        record "capture $name" FAIL "see build-logs/capture-$name.log"
    fi
}
if [ -n "$capture_dir" ] && [ "$built" = 1 ]; then
    section "capture"
    mkdir -p "$capture_dir"
    capture AlphaSamples
    for project in "${demo_projects[@]}"; do
        capture "$project" "$project"
    done
elif [ -n "$capture_dir" ]; then
    record "capture" skip "nothing built"
fi

# ---- release smoke run --------------------------------------------------
if [ "$release" = 1 ] && [ "$run_build" = 1 ]; then
    section "configure and build (release)"
    if cmake --preset release "${launcher_args[@]}" "${engine_args[@]}" -DALPHAENGINE_WARNINGS_AS_ERRORS=ON > "$log_dir/configure-release.log" 2>&1 \
        && rm -f "$runner_output" && cmake --build build-release --target AlphaSamples HelloWorld > "$log_dir/build-release.log" 2>&1; then
        record "build (release)" pass "AlphaSamples HelloWorld"
        if [ "$run_smoke" = 1 ]; then
            section "release smoke run"
            # A Release build runs on the shader variants it compiled and never loads the shader compiler.
            release_smoke() { # name log frames [project] --
                smoke "$@" VK_INSTANCE_LAYERS=
                if grep -q 'Shader compiler: DXC from' "$2"; then
                    record "$1" FAIL "loaded the shader compiler"
                fi
            }
            release_smoke "smoke (release)" "$log_dir/smoke-release.log" "$frames" --
            binary=./build-release/hello_world/HelloWorld release_smoke "smoke hello_world (release)" \
                "$log_dir/smoke-hello_world-release.log" "$demo_frames" --
            for project in "${demo_projects[@]}"; do
                release_smoke "smoke $project (release)" "$log_dir/smoke-$project-release.log" "$demo_frames" \
                    "$project" --
            done
            if [ "$demos" = 1 ] && cook_open_world "cook open_world" "$log_dir/cook-open_world-release.log"; then
                open_world "smoke open_world (release)" "$log_dir/smoke-open_world-release.log" -- VK_INSTANCE_LAYERS=
                if grep -q 'Shader compiler: DXC from' "$log_dir/smoke-open_world-release.log"; then
                    record "smoke open_world (release)" FAIL "loaded the shader compiler"
                fi
            fi
            # FSR 2 at its quality preset held to native by the thresholds the script states.
            section "upscaler capture check"
            release_scripts=$(sed -n 's/^ALPHAENGINE_SCRIPTS_DIR:INTERNAL=//p' build-release/CMakeCache.txt 2>/dev/null)
            if scripts/check_upscaler_capture.sh --runner "$binary" --scripts "$release_scripts" \
                --out "$log_dir/upscaler-capture" > "$log_dir/upscaler-capture.log" 2>&1; then
                record "upscaler capture check" pass "FSR 2 at 0.67 within the thresholds of native"
            else
                grep -E '^FAIL|BELOW' "$log_dir/upscaler-capture.log" | head -20
                record "upscaler capture check" FAIL "see build-logs/upscaler-capture.log"
            fi
            # The image frame generation presents held to the frame rendered at its time.
            section "frame generation capture check"
            if scripts/check_frame_generation_capture.sh --runner "$binary" --scripts "$release_scripts" \
                --out "$log_dir/frame-generation-capture" > "$log_dir/frame-generation-capture.log" 2>&1; then
                record "frame generation capture check" pass "the generated image within the thresholds of the midpoint"
            else
                grep -E '^FAIL|BELOW' "$log_dir/frame-generation-capture.log" | head -20
                record "frame generation capture check" FAIL "see build-logs/frame-generation-capture.log"
            fi
        fi
    else
        grep -E 'error|FAILED' "$log_dir/build-release.log" "$log_dir/configure-release.log" | head -20
        record "build (release)" FAIL "see build-logs/build-release.log"
    fi
fi

# ---- summary ------------------------------------------------------------
section "summary"
printf '%s\n' "${summary[@]}"
if [ "$failed" = 1 ]; then
    echo "check.sh: FAILED"
    exit 1
fi
echo "check.sh: all checks passed"
