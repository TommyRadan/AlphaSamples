#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

# Prints the projects of one shard, a name a line: the directories under
# projects/, dealt out to the shards in turn. CI's smoke jobs run the
# projects in shards, a job each, and check_upscaler_capture.sh --shard
# holds the projects of one.
#
# Usage: scripts/shard_projects.sh <shard>/<shards>
#   <shard>          the shard to print, from 1
#   <shards>         how many shards there are

set -euo pipefail

cd "$(dirname "$0")/.."

if ! [[ "${1:-}" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || ((BASH_REMATCH[1] > BASH_REMATCH[2])); then
    echo "shard_projects.sh: expected <shard>/<shards>, such as 1/3, not '${1:-}'" >&2
    exit 2
fi
shard=${BASH_REMATCH[1]}
shards=${BASH_REMATCH[2]}

index=0
for dir in projects/*/; do
    if ((index % shards == shard - 1)); then
        basename "$dir"
    fi
    index=$((index + 1))
done
