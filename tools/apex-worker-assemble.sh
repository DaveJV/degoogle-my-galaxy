#!/usr/bin/env sh
# Concatenate the reviewed APEX libraries listed in tools/apex-worker.parts
# into one LF-only worker. The Gradle task produces identical bytes.
set -eu
cd "$(dirname "$0")/.."
out="$1"
{
    printf '#!/system/bin/sh\n# Generated from tools/apex-worker.parts. Do not edit.\n'
    tr -d '\r' < tools/apex-worker.parts | while IFS= read -r part; do
        [ -n "$part" ] || continue
        printf '\n# ---- %s\n' "$part"
        tr -d '\r' < "$part"
    done
} > "$out"
