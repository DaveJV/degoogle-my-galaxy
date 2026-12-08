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
# Inventory: every task namespace once, descriptor-pinned namespaces, and
# refusal when an nsfs mount pins a namespace nothing else reaches.
unset -f umount apex_txn_id
P="$tmp/proc"; export APEX_PROC="$P"
mk() { mkdir -p "$(dirname "$P/$1")"; printf '%s\n' "$2" > "$P/$1"; }
mk 1/task/1/ns/mnt 'mnt:[1]'; mkdir -p "$P/1/fd"
mk 2/task/2/ns/mnt 'mnt:[1]'; mk 2/task/3/ns/mnt 'mnt:[2]'; mkdir -p "$P/2/fd"
mk 3/task/3/ns/mnt 'mnt:[1]'; mk 3/fd/5 'mnt:[9]'; mk 3/fd/6 'pipe:[77]'
printf '20 1 0:4 mnt:[9] /dev/pinned rw - nsfs nsfs rw\n' > "$P/3/mountinfo"
printf '1 0 7:88 / / ro - erofs /dev/block/loop11 ro\n' > "$P/1/mountinfo"
# Live synthetic threads must expose readable status and descriptor tables.
for t in "$P"/*/task/*; do
    mkdir -p "$t/fd"
    printf '1 (fixture) S 1 0\n' > "$t/stat"
done
readlink() { case "$1" in "$P"/*) cat "$1";; *) command readlink "$@";; esac; }
inv="$(apex_ns_inventory)"
[ "$(printf '%s\n' "$inv" | wc -l | tr -d ' ')" = 3 ]
printf '%s\n' "$inv" | grep -qx "mnt:\[1\] $P/1/task/1/ns/mnt"
printf '%s\n' "$inv" | grep -qx "mnt:\[2\] $P/2/task/3/ns/mnt"
printf '%s\n' "$inv" | grep -qx "mnt:\[9\] $P/3/fd/5"
printf '21 1 0:4 mnt:[42] /dev/orphan rw - nsfs nsfs rw\n' >> "$P/3/mountinfo"
reject apex_ns_inventory
# A thread-private descriptor table pinning a namespace is found.
sed -i '$d' "$P/3/mountinfo"; mk 2/task/3/fd/7 'mnt:[11]'
apex_ns_inventory | grep -qx "mnt:\[11\] $P/2/task/3/fd/7"
# A present task whose namespace link cannot be read fails the inventory,
# unless it is a zombie that already released its namespaces.
rm "$P/2/task/3/ns/mnt"; printf '3 (worker) S 1 0\n' > "$P/2/task/3/stat"; reject apex_ns_inventory
printf '3 (worker) Z 1 0\n' > "$P/2/task/3/stat"; apex_ns_inventory >/dev/null
# A live thread whose descriptor table cannot be listed fails too.
mk 2/task/3/ns/mnt 'mnt:[2]'; printf '3 (worker) S 1 0\n' > "$P/2/task/3/stat"
mv "$P/2/task/3/fd" "$P/2/task/3/fd.hidden"; reject apex_ns_inventory
printf '3 (worker) Z 1 0\n' > "$P/2/task/3/stat"; apex_ns_inventory >/dev/null
echo 'Namespace inventory: task, thread and descriptor-pinned namespaces; thread descriptor pins and orphan nsfs pin refused; unreadable task fails'

# An unreadable still-existing task or descriptor cannot be treated as gone.
rm -f "$P/2/task/3/ns/mnt" "$P/2/task/3/stat"
reject apex_ns_inventory
printf '3 (worker) Z 1 0\n' > "$P/2/task/3/stat"
apex_ns_inventory >/dev/null
mk 3/fd/8 'mnt:[13]'
readlink() {
    case "$1" in "$P/3/fd/8") return 1;; "$P"/*) cat "$1";; *) command readlink "$@";; esac
}
reject apex_ns_inventory
rm "$P/3/fd/8"
apex_ns_inventory >/dev/null
echo 'Unreadable existing task and descriptor rejected'
