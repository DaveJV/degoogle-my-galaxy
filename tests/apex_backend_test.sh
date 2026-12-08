#!/usr/bin/env sh
# Host-only unit tests. Source isolated definitions, never the backend dispatcher.
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
BACKEND="$ROOT/degoogle.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
sed -n '/^is_allowed_system_path()/,/^mountinfo_root()/p' "$BACKEND" | sed '$d' > "$TMP/locator.sh"
# shellcheck source=/dev/null
. "$TMP/locator.sh"
TARGET='/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000'
APK="$TARGET/PrebuiltGmsCoreVic.apk"
PASS=0
ok() { PASS=$((PASS + 1)); }
for path in "$TARGET" "$APK" "$TARGET/GmsCore.apk" /product/priv-app/GmsCore; do
    is_allowed_system_path "$path" || { echo "Unexpected rejection: $path"; exit 1; }
    ok
done
for path in /apex/com.google.android.gmssystem/priv-app /apex/com.google.android.gmssystem/priv-app/OtherApp/base.apk /apex/com.android.runtime/priv-app/PrebuiltGmsCoreVic/base.apk "$TARGET/../OtherApp/base.apk" "$TARGET/nested/base.apk" "$TARGET"evil/base.apk; do
    if is_allowed_system_path "$path"; then echo "Unexpected acceptance: $path"; exit 1; fi
    ok
done
pm_paths() { printf '%s\n' '/data/app/~~example/com.google.android.gms-example/base.apk'; }
dumpsys() {
    printf '%s\n' '    codePath=/data/app/~~example/com.google.android.gms-example' '    pkgFlags=[ SYSTEM UPDATED_SYSTEM_APP ]' "    codePath=$TARGET"
    if [ "$MODE" != no_module ]; then printf '%s\n' '    apexModuleName=com.google.android.gmssystem'; fi
    if [ "$MODE" = ambiguous ]; then printf '%s\n' "    codePath=$TARGET""1"; fi
}
global() {
    if [ "$1" = readlink ]; then printf '%s\n' "$3"; return 0; fi
    if [ "$1" = test ] && [ "$2" = -f ] && [ "$MODE" != absent ]; then [ "$3" = "$APK" ]; return $?; fi
    return 1
}
for MODE in valid ambiguous no_module absent; do
    locate_package GMS com.google.android.gms
    EXPECT=''
    [ "$MODE" != valid ] || EXPECT="$APK"
    [ "$GMS_ORIGINAL_SYSTEM_PATH" = "$EXPECT" ] || { echo "Unexpected locator result for $MODE: $GMS_ORIGINAL_SYSTEM_PATH"; exit 1; }
    ok
done
# Exercise the production membership and cleanup guards without mutating packages.
(
GMS_PKG=com.google.android.gms
GSF_PKG=com.google.android.gsf
STORE_PKG=com.android.vending
check_root() { :; }
say() { :; }
sleep() { :; }
pm_path() { printf '/data/app/example/%s/base.apk\n' "$1"; }
pm() { printf '%s\n' "$*" >> "$TMP/pm-calls"; }
dumpsys() {
    [ "$CASE" != error ] || return 1
    if [ "$2" = "$GMS_PKG" ] && [ "$CASE" = membership ]; then
        printf '    apexModuleName=com.google.android.gmssystem\n'
    elif [ "$2" = "$STORE_PKG" ] && [ "$CASE" = store ]; then
        printf '    codePath=/apex/com.android.vending/priv-app/Store\n'
    elif [ "$CASE" != empty ]; then
        printf '    apexModuleName=null\n    codePath=/data/app/update\n'
    fi
}
sed -n '/^cleanup()/,/^SNAPSHOT_CACHE_LOADED=/p' "$BACKEND" | sed '$d' > "$TMP/cleanup.sh"
. "$TMP/cleanup.sh"
for CASE in membership store error empty; do
    : > "$TMP/pm-calls"
    if cleanup; then echo "Unsafe cleanup accepted: $CASE"; exit 1; fi
    [ ! -s "$TMP/pm-calls" ] || exit 1
done
CASE=stock
cleanup
grep -qx 'uninstall com.google.android.gms' "$TMP/pm-calls"
grep -qx 'uninstall com.android.vending' "$TMP/pm-calls"
)
ok; ok; ok; ok; ok
apex_mutation_blocked() { return 1; }
# Verify only the early guard, not the rest of preflight which probes the device.
awk '/^    if has_apex_path "\$gms_now"/ { active=1 } active && /^    case "\$SELINUX"/ { exit } active { print }' "$BACKEND" > "$TMP/guard.sh"
emit() { printf '%s=%s\n' "$1" "$2"; }
guard() {
    gms_now="$1"; gsf_now=''; store_now=''
    GMS_ORIGINAL_SYSTEM_PATH="$2"; GSF_ORIGINAL_SYSTEM_PATH=''; STORE_ORIGINAL_SYSTEM_PATH=''
    TARGET_GMS="$3"; TARGET_GSF="$4"; TARGET_STORE="$5"
    . "$TMP/guard.sh"
}
for field in active original gms gsf store; do
    a=''; o=''; g=''; f=''; v=''
    case "$field" in active) a="$APK";; original) o="$APK";; gms) g="$TARGET";; gsf) f="$TARGET";; store) v="$TARGET";; esac
    if guard "$a" "$o" "$g" "$f" "$v" > "$TMP/out"; then echo "Guard failed: $field"; exit 1; else rc=$?; fi
    [ "$rc" = 3 ] && grep -q '^PREFLIGHT_STATUS=FAIL$' "$TMP/out" || exit 1
    ok
done
guard /product/priv-app/GmsCore/base.apk '' '' '' '' >/dev/null
ok
# APEX recovery visibility fixtures based on the reported Android 17 layout.
sed -n '/^apex_mountinfo_clear()/,/^is_mounted()/p' "$BACKEND" | sed '$d' > "$TMP/apex-recovery.sh"
. "$TMP/apex-recovery.sh"
printf '%s\n' \
 '57 39 0:23 / /apex rw,nosuid,nodev,noexec,relatime - tmpfs tmpfs rw' \
 '218 57 7:192 / /apex/com.google.android.gmssystem@2624360 ro,nodev - erofs /dev/block/loop24 ro' \
 '219 57 7:192 / /apex/com.google.android.gmssystem ro,nodev - erofs /dev/block/loop24 ro' > "$TMP/stock"
apex_mountinfo_clear "$TMP/stock" "$TARGET"
ok
for mp in "$TARGET" "$TARGET/PrebuiltGmsCoreVic.apk" "/apex/com.google.android.gmssystem@2624360/priv-app/PrebuiltGmsCoreVic@362204000" "/apex/com.google.android.gmssystem/priv-app"; do
    cp "$TMP/stock" "$TMP/masked"
    printf '800 219 253:1 /local/tmp/degoogle-mask/gms %s rw - f2fs /dev/block/dm-1 rw\n' "$mp" >> "$TMP/masked"
    if apex_mountinfo_clear "$TMP/masked" "$TARGET"; then echo "Unsafe recovery accepted: $mp"; exit 1; fi
    ok
done
: > "$TMP/empty"
if apex_mountinfo_clear "$TMP/empty" "$TARGET"; then exit 1; fi
ok
if apex_mountinfo_clear "$TMP/missing" "$TARGET"; then exit 1; fi
ok
cat "$TMP/stock" "$TMP/stock" > "$TMP/duplicate"
if apex_mountinfo_clear "$TMP/duplicate" "$TARGET"; then exit 1; fi
ok
sed '/gmssystem@2624360/d' "$TMP/stock" > "$TMP/no-alias"
if apex_mountinfo_clear "$TMP/no-alias" "$TARGET"; then exit 1; fi
ok
sed '/gmssystem@2624360/s/7:192/7:193/' "$TMP/stock" > "$TMP/different-device"
if apex_mountinfo_clear "$TMP/different-device" "$TARGET"; then exit 1; fi
ok
sed '/gmssystem@2624360/s/ro,nodev/rw,nodev/' "$TMP/stock" > "$TMP/writable-alias"
if apex_mountinfo_clear "$TMP/writable-alias" "$TARGET"; then exit 1; fi
ok
apex_payloads_can_be_removed /product/priv-app/GmsCore
ok
# Namespace selection is fail-closed for missing or mismatched services.
(
getprop() { [ "$1" = ro.zygote ] && printf '%s\n' "$ZYGOTE_CONFIG"; }
pidof() {
    case "$1" in
        servicemanager) printf '201\n';;
        zygote64) [ "$NS_CASE" != missing ] && printf '202\n';;
        system_server) [ "$NS_CASE" != multiple ] && printf '203\n' || printf '203 204\n';;
        *) return 1;;
    esac
}
readlink() {
    case "$1" in
        /proc/1/ns/mnt) printf 'mnt:[4026532595]\n';;
        /proc/201/ns/mnt) [ "$NS_CASE" = different ] && printf 'mnt:[5678]\n' || printf 'mnt:[4026532595]\n';;
        /proc/202/ns/mnt) printf 'mnt:[4026535693]\n';;
        /proc/203/ns/mnt) [ "$NS_CASE" = shared_child ] && printf 'mnt:[4026535693]\n' || printf 'mnt:[4026535694]\n';;
        *) return 1;;
    esac
}
ZYGOTE_CONFIG=zygote64
NS_CASE=valid
[ "$(apex_runtime_anchor)" = 201 ] || exit 1
for NS_CASE in different missing multiple shared_child; do
    if apex_runtime_anchor >/dev/null; then exit 1; fi
done
ZYGOTE_CONFIG=zygote64_32
NS_CASE=valid
if apex_runtime_anchor >/dev/null; then exit 1; fi
)
ok; ok; ok; ok; ok; ok
# Verify that manual/automatic restart cannot bypass the APEX activation gate.
awk '/^soft_reboot\(\)/ { start=1 } start && /^    if has_apex_path/ { active=1 } active && /^    source=/ { exit } active { print }' "$BACKEND" > "$TMP/restart-guard.sh"
fail_en() { return "$1"; }
restart_guard() {
    GMS_PATH="$1"; GMS_ORIGINAL_SYSTEM_PATH="$2"; TARGET_GMS="$3"
    . "$TMP/restart-guard.sh"
}
for field in active original target; do
    a=''; o=''; g=''
    case "$field" in active) a="$APK";; original) o="$APK";; target) g="$TARGET";; esac
    if restart_guard "$a" "$o" "$g"; then echo "Unsafe restart accepted: $field"; exit 1; else rc=$?; fi
    [ "$rc" = 5 ] || exit 1
    ok
done
restart_guard /product/priv-app/GmsCore/base.apk '' ''
ok
# Legacy mutations refuse to run beside an open APEX transaction.
sed -n '/^APEX_TRANSACTION_DIR=/,/^}/p' "$BACKEND" > "$TMP/gate.sh"
say() { :; }
DEGOOGLE_APEX_COORD_DIR="$TMP/apex-txn"
. "$TMP/gate.sh"
( apex_transaction_gate ) || { echo 'gate refused without a transaction'; exit 1; }; ok
mkdir "$TMP/apex-txn"
if ( apex_transaction_gate ); then echo 'gate allowed staged transaction'; exit 1; fi; ok
printf 'ACTIVE\n' > "$TMP/apex-txn/phase"
if ( apex_transaction_gate ); then echo 'gate allowed active transaction'; exit 1; fi; ok
printf 'RESTORED\n' > "$TMP/apex-txn/phase"
( apex_transaction_gate ) || { echo 'gate refused restored transaction'; exit 1; }; ok
[ "$(grep -c '^    apex_transaction_gate$' "$BACKEND")" = 1 ]; ok
for op in finalize soft_reboot; do
    awk -v op="$op" '$0==op"()" { found=1 } found && /^    require_lock$/ { locked=1 } found && /^}/ { exit } END { exit !locked }' "$BACKEND"
done
ok
cmp "$BACKEND" "$ROOT/app/src/main/assets/root/degoogle.sh"
printf '%s APEX backend assertions passed; asset parity confirmed.\n' "$PASS"
