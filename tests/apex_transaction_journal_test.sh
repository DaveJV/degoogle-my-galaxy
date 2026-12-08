#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-transaction-journal.sh
APEX_TXN_DIR=$(mktemp -d)
trap 'rm -rf "$APEX_TXN_DIR"' EXIT
APEX_TXN_BOOT=boot
stat() { printf '0:0:700\n'; }
cat() { if [ "$1" = /proc/sys/kernel/random/boot_id ]; then echo boot; else command cat "$@"; fi; }
sync() { return "${sync_fail:-0}"; }
target=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk
source="$APEX_TXN_DIR/GmsCore.apk"
root="/adb/${APEX_TXN_DIR##*/}/GmsCore.apk"
device=254:74; stock=123:456:789
record() { apex_txn_record "$1" "$source" "$target" "$device" "$root" "$stock"; }
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }
reject record SEALED
record INTENT
reject record INTENT
stock=123:456:999; reject record SEALED; stock=123:456:789
record SEALED
reject record INTENT
source2="$APEX_TXN_DIR/permissions.xml"
root2="/adb/${APEX_TXN_DIR##*/}/permissions.xml"
target2=/apex/com.google.android.gmssystem/etc/permissions/privapp_allowlist_com.google.android.gmssystem.xml
reject apex_txn_record INTENT "$source2" "/product/etc/permissions/privapp-permissions-google-product.xml" "$device" "$root2" "$stock"
apex_txn_record INTENT "$source2" "$target2" "$device" "$root2" "$stock"
grep -qx state=SEALED "$APEX_TXN_DIR/gms.journal"
sync_fail=1; reject record UNMOUNT_INTENT; sync_fail=0
grep -qx state=SEALED "$APEX_TXN_DIR/gms.journal"
record UNMOUNT_INTENT
record UNMOUNT_INTENT
record RESTORED
record RESTORED
APEX_TXN_BOOT=other; reject record RESTORED
echo 'APEX write-ahead journal tests passed'
