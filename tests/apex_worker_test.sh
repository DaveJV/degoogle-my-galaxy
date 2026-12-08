#!/usr/bin/env bash
# Assembled worker: asset parity, read-only status protocol, lock, watchdog,
# command gating and unstarted-transaction discard. Fixtures only.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }
n=0; ok() { n=$((n+1)); }

sh tools/apex-worker-assemble.sh "$tmp/worker.sh"
cmp -s "$tmp/worker.sh" app/src/main/assets/root/apex-worker.sh; ok
! grep -q $'\r' "$tmp/worker.sh"; ok
head -1 "$tmp/worker.sh" | grep -qx '#!/system/bin/sh'; ok

APEX_WORKER_SOURCE_ONLY=1
. "$tmp/worker.sh"
sync() { :; }
apex_sleep() { :; }
fp="$APEX_FINGERPRINT"
getprop() { case "$1" in ro.build.fingerprint) echo "$fp";; init.svc.zygote) echo "${zygote:-running}";; esac; }
uid=0; id() { echo "$uid"; }
cur_boot=aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa
apex_artifact_boot_id() { echo "$cur_boot"; }
APEX_PROC="$tmp/proc"; mkdir -p "$APEX_PROC/4242" "$APEX_PROC/5555"
procstat() { printf '%s (sh) S' "$1" > "$APEX_PROC/$1/stat"; for i in $(seq 4 21); do printf ' 0' >> "$APEX_PROC/$1/stat"; done; printf ' %s 0\n' "$2" >> "$APEX_PROC/$1/stat"; }
procstat 4242 900; procstat 5555 901
APEX_COORD_DIR="$tmp/coord"; APEX_WORKER="$APEX_COORD_DIR/worker.sh"
st() { apex_worker_status | grep "^$1=" | cut -d= -f2-; }

# ---- status protocol (read-only)
[ "$(st APEX_TXN)" = NONE ] && [ "$(st APEX_ACTION)" = NONE ] && [ "$(st APEX_SCOPE)" = SUPPORTED ]; ok
fp=other; [ "$(st APEX_SCOPE)" = UNSUPPORTED ]; fp="$APEX_FINGERPRINT"; ok
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
mkdir -p "$APEX_COORD_DIR"; echo "$cur_boot" > "$APEX_COORD_DIR/epoch"
echo ACTIVE > "$APEX_COORD_DIR/phase"
[ "$(st APEX_ACTION)" = RESTORE_OPTIONAL ] && [ "$(st APEX_LIMITATION)" = NATIVE_LIBS_UNAVAILABLE ]; ok
[ "$(st APEX_BOOT_CHANGED)" = 0 ] && [ "$(st APEX_RUNNING)" = 0 ]; ok
echo NEW > "$APEX_COORD_DIR/phase"; [ "$(st APEX_ACTION)" = BLOCKED ]; ok
echo RESTORE_INSTALLING > "$APEX_COORD_DIR/phase"; echo BLOCKED:RESTORE_INSTALLING > "$APEX_COORD_DIR/result"
cur_boot=bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb
[ "$(st APEX_ACTION)" = RESTORE_REQUIRED ] && [ "$(st APEX_BOOT_CHANGED)" = 1 ]; ok
[ "$(st APEX_RESULT)" = BLOCKED:RESTORE_INSTALLING ] && [ -z "$(st APEX_LIMITATION)" ]; ok
[ "$(cat "$APEX_COORD_DIR/phase")" = RESTORE_INSTALLING ] && [ "$(cat "$APEX_COORD_DIR/epoch")" != "$cur_boot" ]; ok
mv "$APEX_COORD_DIR/phase" "$tmp/p"; mkdir "$APEX_COORD_DIR/phase"
[ "$(st APEX_TXN)" = CORRUPT ] && [ "$(st APEX_ACTION)" = BLOCKED ]; ok
rmdir "$APEX_COORD_DIR/phase"; mv "$tmp/p" "$APEX_COORD_DIR/phase"

# ---- lock: kernel-held flock on a file outside the transaction directory.
# The host has no flock(1); the fake models one exclusive holder.
APEX_LOCK_FILE="$tmp/apex.lock"; holder="$tmp/holder"; rm -f "$holder"
flock() {
    [ "$1" = -n ] || return 2
    if [ -e "$holder" ]; then return 1; fi
    [ "${claim:-1}" = 1 ] && : > "$holder"
    return 0
}
claim=0
[ "$(st APEX_RUNNING)" = 0 ]; [ ! -e "$holder" ]; ok
: > "$holder"
[ "$(st APEX_ACTION)" = WAIT ] && [ "$(st APEX_RUNNING)" = 1 ]; ok
APEX_SELF_PID=5555; APEX_LOCK_TRIES=2; reject apex_worker_lock; ok
rm -f "$holder"; claim=1; apex_worker_lock; [ -e "$holder" ]
[ "$(cat "$APEX_COORD_DIR/owner")" = "5555 901" ]; ok
apex_worker_unlock; rm -f "$holder"; claim=0
rm -f "$APEX_LOCK_FILE"; [ "$(st APEX_RUNNING)" = 0 ] && [ ! -e "$APEX_LOCK_FILE" ]; ok

# ---- command gating
rc=0; apex_worker_main activate /data/adb/x /data/adb/y /data/adb/z 2>/dev/null || rc=$?; [ "$rc" = 2 ]; ok
rc=0; apex_worker_main activate --supervised-gms-only-test a b 2>/dev/null || rc=$?; [ "$rc" = 2 ]; ok
rc=0; APEX_EXPECT_NS= apex_worker_main _hash "$APEX_GMS_TARGET" 2>/dev/null || rc=$?; [ "$rc" != 0 ]; ok
rc=0; apex_worker_main bogus 2>/dev/null || rc=$?; [ "$rc" = 2 ]; ok
uid=1000; reject apex_worker_launch restore "$tmp/worker.sh" 2>/dev/null; uid=0; ok
fp=other; reject apex_worker_launch restore "$tmp/worker.sh" 2>/dev/null; fp="$APEX_FINGERPRINT"; ok
: > "$APEX_LOCK_FILE"; : > "$holder"
reject apex_worker_launch restore "$tmp/worker.sh" 2>/dev/null; rm -f "$holder"; ok
launched=""; setsid() { launched="$* inherited=${APEX_LOCK_INHERITED:-0}"; }
echo NEW > "$APEX_COORD_DIR/phase"
reject apex_worker_launch restore "$tmp/worker.sh" 2>/dev/null; [ -z "$launched" ] && [ ! -e "$holder" ]; ok
echo RESTORE_INSTALLING > "$APEX_COORD_DIR/phase"; claim=1
apex_worker_launch restore "$tmp/worker.sh" >/dev/null
[ "$launched" = "sh $APEX_COORD_DIR/worker.sh _supervise restore inherited=1" ] && cmp -s "$tmp/worker.sh" "$APEX_COORD_DIR/worker.sh"; ok
rm -f "$holder"; claim=0
# The supervisor reuses the inherited, already held descriptor.
: > "$holder"; APEX_LOCK_INHERITED=1; flock() { [ "$1" = -n ] && [ "$2" = 9 ]; }
apex_worker_lock; [ -z "${APEX_LOCK_INHERITED:-}" ]; rm -f "$holder"; ok
flock() {
    [ "$1" = -n ] || return 2
    if [ -e "$holder" ]; then return 1; fi
    [ "${claim:-1}" = 1 ] && : > "$holder"
    return 0
}

# ---- watchdog: one journal-driven recovery once the lock is free; a long stop
# is recorded, never answered with a PID signal.
calls="$tmp/calls"; : > "$calls"
apex_worker_supervise() { echo "supervise $1 tries=${APEX_LOCK_TRIES:-}" >> "$calls"; return 0; }
kill() { echo "kill $*" >> "$calls"; }
echo ACTIVE > "$APEX_COORD_DIR/phase"; apex_worker_watchdog; [ ! -s "$calls" ]; ok
echo RESTORE_UNBINDING > "$APEX_COORD_DIR/phase"; apex_worker_watchdog
[ "$(cat "$calls")" = 'supervise watchdog-recover tries=1' ]; ok
# Losing the takeover race keeps watching instead of running twice.
: > "$calls"
apex_worker_lock_alive() { return 1; }
apex_worker_supervise() { echo "supervise $1" >> "$calls"; echo RESTORED > "$APEX_COORD_DIR/phase"; return 3; }
apex_worker_watchdog; [ "$(grep -c supervise "$calls")" = 1 ]; ok
apex_worker_supervise() { echo "supervise $1 tries=${APEX_LOCK_TRIES:-}" >> "$calls"; return 0; }
echo RESTORE_UNBINDING > "$APEX_COORD_DIR/phase"
: > "$calls"; : > "$APEX_COORD_DIR/events"; zygote=stopped; APEX_STOP_DEADLINE=-1
apex_worker_lock_alive() { [ ! -e "$tmp/released" ]; }
date() { [ "$(grep -c WATCHDOG_DEADLINE "$APEX_COORD_DIR/events")" -ge 1 ] && touch "$tmp/released"; echo 100; }
apex_worker_watchdog
! grep -q '^kill' "$calls" && grep -q '^supervise' "$calls"; ok
[ "$(grep -c WATCHDOG_DEADLINE "$APEX_COORD_DIR/events")" = 1 ]; ok
rm -f "$tmp/released"; unset -f date

# ---- discard only a never-started transaction with empty vaults, under the lock
. "$tmp/worker.sh"
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
apex_artifact_boot_id() { echo "$cur_boot"; }
claim=1; rm -f "$holder"
d="$tmp/discard"; APEX_COORD_DIR="$d/coord"; APEX_WORKER="$APEX_COORD_DIR/worker.sh"
mkdir -p "$APEX_COORD_DIR/bin" "$d/code" "$d/ce" "$d/de" "$d/txn"
touch "$d/txn/GmsCore.apk" "$d/txn/permissions.xml" "$APEX_COORD_DIR/context" "$APEX_COORD_DIR/paths"
apex_platform_load() {
    APEX_CODE_VAULT="$d/code"; APEX_CE_VAULT="$d/ce"; APEX_DE_VAULT="$d/de"; APEX_TXN="$d/txn"
}
apex_platform_init_rows() { echo 0; }
removed="$tmp/removed"; : > "$removed"
apex_worker_unstage() { echo "$APEX_STAGED" > "$removed"; }
apex_worker_unlock() { rm -f "$holder"; }
touch "$d/ce/com.google.android.gms"
reject apex_worker_discard_unstarted; [ ! -s "$removed" ] && [ ! -e "$holder" ]; ok
rm "$d/ce/com.google.android.gms"; echo PRESERVED > "$APEX_COORD_DIR/phase"
reject apex_worker_discard_unstarted; [ ! -s "$removed" ]; ok
rm "$APEX_COORD_DIR/phase"; touch "$d/txn/gms.journal"
reject apex_worker_discard_unstarted; ok
rm "$d/txn/gms.journal"; : > "$holder"
reject apex_worker_discard_unstarted; [ ! -s "$removed" ]; rm -f "$holder"; ok
apex_worker_discard_unstarted || true
grep -q "$d/txn" "$removed" && grep -q "$APEX_COORD_DIR" "$removed"; ok

echo "PASS: $n worker asset, status, lock, gating, watchdog and discard checks"
