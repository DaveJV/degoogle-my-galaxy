#!/usr/bin/env sh
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
sed '/^main "\$@"$/d' "$HERE/../tools/apex-stage-probe.sh" > "$TMP/functions"
. "$TMP/functions"
# Host-only fake ownership/SELinux commands; actual copy and digest verification.
stat() { printf '%s\n' "${OWN:-1000:1000:644}"; }
ls() { printf '%s\n' "-rw-r--r-- 1 system system ${CTX:-u:object_r:system_file:s0} 7 date path"; }
chown() { [ "${FAIL:-}" != owner ]; }
chmod() { [ "${FAIL:-}" != mode ]; }
chcon() { [ "${FAIL:-}" != context ]; }
cp() { command cp "$@"; if [ "${FAIL:-}" = corrupt ]; then printf x >> "$2"; fi; }
src="$TMP/input"
dst="$TMP/output"
printf payload > "$src"
expected="$(sha256sum "$src")"; expected="${expected%% *}"
count=0
pass() { count=$((count+1)); }
stage_copy "$src" "$dst" "$expected"
pass
# Existing destination cannot be overwritten.
if stage_copy "$src" "$dst" "$expected"; then exit 1; fi
pass
rm "$dst"
if stage_copy "$src" "$dst" wrong; then exit 1; fi
[ ! -e "$dst" ]
pass
for FAIL in owner mode context corrupt; do
    if stage_copy "$src" "$dst" "$expected"; then exit 1; fi
    rm "$dst"
    pass
done
FAIL=
OWN=0:0:644
if stage_copy "$src" "$dst" "$expected"; then exit 1; fi
rm "$dst"; pass
OWN=1000:1000:644
CTX=u:object_r:shell_data_file:s0
if stage_copy "$src" "$dst" "$expected"; then exit 1; fi
rm "$dst"; pass
CTX="$LABEL"
if stage_copy "$TMP/missing" "$dst" "$expected"; then exit 1; fi
pass
printf '%s staging assertions passed\n' "$count"
