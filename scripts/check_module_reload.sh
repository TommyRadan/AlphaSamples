#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Checks that a tools build on the shared engine reloads the native
# sample's game module library while the game runs: starts the showcases'
# runner on the native_sample project, which loads AlphaSamplesGameplay,
# waits until its crate rain is enabled, copies the library's second build
# (next/, whose crate rain falls at speed 2) over the library's file, as a
# rebuild would, and checks the log shows the reload, the second build's
# code running, the crates spawned so far kept, and a clean exit.
#
#   scripts/check_module_reload.sh <runner directory> [launcher...] -- [runner arguments...]
#
# e.g. scripts/check_module_reload.sh Binaries xvfb-run -a -- --backend vulkan
#
# RELOAD_FRAMES sets how many frames the runner renders before it quits
# (default 1500): enough for the reload, a few seconds after the first
# build starts, on a renderer as slow as the one it runs on. The runner
# gets RELOAD_TIMEOUT seconds (default 180) to finish them. Each step
# prints a line, so a run that fails shows where it stopped. A run that
# fails prints the runner's log and the crash report it names, and with
# RELOAD_ARTIFACTS set copies both into that directory.

set -euo pipefail

if [ $# -lt 1 ]; then
    echo "usage: $0 <runner directory> [launcher...] -- [runner arguments...]" >&2
    exit 2
fi
directory="$1"
shift
launcher=()
while [ $# -gt 0 ] && [ "$1" != "--" ]; do
    launcher+=("$1")
    shift
done
if [ $# -gt 0 ]; then
    shift
fi
arguments=("$@")

case "$(uname -s)" in
    Linux) runner="${directory}/AlphaSamples"; library="AlphaSamplesGameplay.so" ;;
    Darwin) runner="${directory}/AlphaSamples"; library="AlphaSamplesGameplay.dylib" ;;
    *) runner="${directory}/AlphaSamples.exe"; library="AlphaSamplesGameplay.dll" ;;
esac
test -f "${directory}/${library}"
test -f "${directory}/next/${library}"

project="$(cd "$(dirname "$0")/.." && pwd)/projects/native_sample"
log="$(mktemp)"
trap 'rm -f "${log}"' EXIT

# Prints the runner's log and the crash report it names, and keeps both in
# RELOAD_ARTIFACTS when it is set.
report_failure() {
    cat "${log}" >&2
    local crash
    crash="$(sed -n 's/^AlphaEngine: crash report: //p' "${log}" | tail -1)"
    if [ -n "${crash}" ] && [ -f "${crash}" ]; then
        echo "The crash report, ${crash}:" >&2
        cat "${crash}" >&2
    fi
    if [ -n "${RELOAD_ARTIFACTS:-}" ]; then
        mkdir -p "${RELOAD_ARTIFACTS}"
        cp "${log}" "${RELOAD_ARTIFACTS}/runner.log"
        if [ -n "${crash}" ] && [ -f "${crash}" ]; then
            cp "${crash}" "${RELOAD_ARTIFACTS}/"
        fi
    fi
}

# Waits up to $2 seconds for the log to show the extended regular
# expression $1, failing if the runner exits first.
wait_for() {
    local pattern="$1" seconds="$2"
    echo "Waiting up to ${seconds} s for '${pattern}'"
    for _ in $(seq $((seconds * 4))); do
        if grep -Eq -- "${pattern}" "${log}"; then
            return 0
        fi
        if ! kill -0 "${pid}" 2>/dev/null; then
            break
        fi
        sleep 0.25
    done
    grep -Eq -- "${pattern}" "${log}" && return 0
    echo "The log never showed '${pattern}':" >&2
    report_failure
    kill "${pid}" 2>/dev/null || true
    return 1
}

${launcher[@]+"${launcher[@]}"} "${runner}" --project "${project}" ${arguments[@]+"${arguments[@]}"} --width 640 --height 360 --frames "${RELOAD_FRAMES:-1500}" --fail-on-error \
    > "${log}" 2>&1 &
pid=$!
echo "Started the runner (${RELOAD_FRAMES:-1500} frames)"

wait_for "Installing game module: native_sample" 120
wait_for "native sample crate rain: speed 1" 60
# Let it rain a while, then rebuild.
sleep 3
cp "${directory}/next/${library}" "${directory}/${library}"
echo "Copied the second build over ${library}"
wait_for "Module library 'AlphaSamplesGameplay' reloaded" 60
wait_for "native sample crate rain: speed 2" 30

# The runner finishes its frames and quits; one that does not in time is
# stopped and fails the check with its log.
echo "Waiting up to ${RELOAD_TIMEOUT:-180} s for the runner to quit"
for _ in $(seq $((${RELOAD_TIMEOUT:-180} * 4))); do
    if ! kill -0 "${pid}" 2>/dev/null; then
        break
    fi
    sleep 0.25
done
if kill -0 "${pid}" 2>/dev/null; then
    kill "${pid}" 2>/dev/null || true
    echo "The runner did not quit within ${RELOAD_TIMEOUT:-180} seconds:" >&2
    report_failure
    exit 1
fi
status=0
wait "${pid}" || status=$?
grep -E "Module library|native sample crate rain" "${log}"
if [ "${status}" -ne 0 ]; then
    echo "The runner exited with ${status}:" >&2
    report_failure
    exit 1
fi
# The crates the first build spawned came through the reload.
spawned="$(grep -Eo 'native sample crate rain: speed 2, spawned [0-9]+' "${log}" | head -1 | awk '{print $NF}')"
if [ -z "${spawned}" ] || [ "${spawned}" -lt 1 ]; then
    echo "The reloaded crate rain started from ${spawned:-nothing} crates spawned, not the count it had" >&2
    exit 1
fi
echo "Reloaded AlphaSamplesGameplay: the second build runs, with ${spawned} crates spawned"
