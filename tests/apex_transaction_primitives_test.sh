#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-transaction-primitives.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export APEX_TXN_MOUNTINFO="$tmp/mountinfo"
src="$tmp/source"; dst="$tmp/target"; helper="$tmp/helper"
touch "$src" "$dst"
device=254:74; root=/adb/stage/GmsCore.apk; stock=stock
state=none
log="$tmp/journal"
base() { printf '1 0 7:88 / / ro - erofs /dev/block/loop11 ro\n' > "$APEX_TXN_MOUNTINFO"; }
row() { printf '42 1 %s %s %s %s %s - f2fs /dev/block/dm-74 rw\n' "$device" "$root" "$dst" "$1" "${2:-}" >> "$APEX_TXN_MOUNTINFO"; }
apex_txn_id() {
    if [ "$1" = "$src" ]; then echo payload
    elif grep -q " $dst " "$APEX_TXN_MOUNTINFO"; then echo payload
    else echo stock; fi
}
apex_txn_record() { printf '%s\n' "$1" >> "$log"; [ "${fail_record:-}" != "$1" ]; }
mount() { [ "${fail_mount:-0}" = 0 ] || return 1; row rw,nosuid,nodev,noatime; }
umount() { [ "${fail_unmount:-0}" = 0 ] || return 1; base; }
# Helper implemented by shell function in the host harness.
seal() {
    [ "${fail_seal:-0}" = 0 ] || return 1
    sed -i 's/ rw,nosuid,nodev,/ ro,nosuid,nodev,/' "$APEX_TXN_MOUNTINFO"
}
reset() { base; : > "$log"; fail_record=; fail_mount=0; fail_unmount=0; fail_seal=0; }
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }
bind() { apex_txn_bind "$src" "$dst" "$device" "$root" seal; }
undo() { apex_txn_undo "$src" "$dst" "$device" "$root" "$stock"; }
reset; bind; [ "$(cat "$log")" = "$(printf 'INTENT\nSEALED')" ]; undo
[ "$(tail -n1 "$log")" = RESTORED ]; [ -z "$(apex_txn_row "$dst")" ]
reset; fail_record=INTENT; reject bind; [ -z "$(apex_txn_row "$dst")" ]
reset; fail_mount=1; reject bind; undo
reset; fail_seal=1; reject bind; undo
reset; fail_record=SEALED; reject bind; undo
reset; bind; fail_unmount=1; reject undo; [ -n "$(apex_txn_row "$dst")" ]; fail_unmount=0; undo
reset; row rw,nosuid,nodev,noatime shared:5; reject undo
reset; row rw,nosuid,nodev,noatime; row rw,nosuid,nodev,noatime; reject undo
reset; root=/foreign; row rw,nosuid,nodev,noatime; root=/adb/stage/GmsCore.apk; reject undo
reset; row rw,nosuid,nodev,noatime; reject bind
reset; undo; [ "$(tail -n1 "$log")" = RESTORED ]
reset; row rw,nosuid,nodev,noexec,noatime; apex_txn_seal "$src" "$dst" "$device" "$root" seal; undo
reset; row rw,nosuid,nodev,relatime; reject apex_txn_seal "$src" "$dst" "$device" "$root" seal
echo '13 APEX transaction cases passed'
