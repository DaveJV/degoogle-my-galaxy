#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-transaction-primitives.sh
. tools/apex-namespace-recovery.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/task/ns"
readlink() { if [ "$1" = "$tmp/task/ns/mnt" ]; then printf "%s\n" "mnt:[1234]"; else command readlink "$@"; fi; }
printf '123 (process ) with spaces) S' > "$tmp/task/stat"
for i in $(seq 4 21); do printf ' 0' >> "$tmp/task/stat"; done
printf ' 98765 0 0\n' >> "$tmp/task/stat"
[ "$(apex_ns_task_identity "$tmp/task")" = 'mnt:[1234] 98765' ]
printf 'bad' > "$tmp/task/stat"
if apex_ns_task_identity "$tmp/task"; then exit 1; fi
export APEX_TXN_MOUNTINFO="$tmp/mountinfo"
src="$tmp/source"; dst="$tmp/target"; touch "$src" "$dst"
base() { printf '1 0 7:88 / / ro - erofs /dev/block/loop11 ro\n' > "$APEX_TXN_MOUNTINFO"; }
row() { printf '42 1 %s /adb/stage/GmsCore.apk %s ro,nosuid,nodev,noatime %s - f2fs /dev/block/dm-74 rw\n' "$1" "$dst" "${2:-}" >> "$APEX_TXN_MOUNTINFO"; }
apex_txn_id() {
    if [ "$1" = "$src" ] || grep -Fq " $dst " "$APEX_TXN_MOUNTINFO"; then echo payload; else echo stock; fi
}
umount() { [ "${busy:-0}" = 0 ] || return 1; base; }
undo() { apex_ns_undo_one "$src" "$dst" 254:74 /adb/stage/GmsCore.apk stock; }
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
base; undo
row 254:74; undo; undo
row 254:75; reject undo
base; row 254:74 shared:3; reject undo
base; row 254:74; row 254:74; reject undo
base; row 254:74; busy=1; reject undo; busy=0; undo
echo 'Namespace identity and rollback tests passed'
