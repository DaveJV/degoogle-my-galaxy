#!/usr/bin/env bash
# Fixture tests for the concrete APEX platform adapters. No device commands:
# every Android tool is a shell function and all paths are temporary.
set -eu
cd "$(dirname "$0")/.."
for f in $(cat tools/apex-worker.parts | tr -d '\r' | grep -v apex-worker.body.sh); do . "$f"; done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }
n=0; ok() { n=$((n+1)); }
sync() { :; }
apex_sleep() { :; }

# ---- device number decoding (mountinfo major:minor)
stat() { if [ "$1" = -c ] && [ "$2" = %d ]; then echo "$fake_dev"; else command stat "$@"; fi; }
fake_dev=65098; [ "$(apex_platform_devno x)" = 254:74 ]; ok
fake_dev=1234567890123; reject apex_platform_devno x; ok
unset -f stat

# ---- context values are exact, single-line
APEX_COORD_DIR="$tmp/coord"; mkdir -p "$APEX_COORD_DIR"
printf 'schema=1\nversion=252\nversion=253\nuid=10270\n' > "$APEX_COORD_DIR/context"
[ "$(apex_ctx uid)" = 10270 ]; reject apex_ctx version; reject apex_ctx missing; ok

# ---- microG identity from dumpsys (active block only)
dump() {
cat <<EOF
Packages:
  Package [com.google.android.gms] (1a2b):
    appId=10270
    codePath=${CODE:-/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000}
    versionCode=${VER:-252432036} minSdk=21 targetSdk=34
    apexModuleName=com.google.android.gmssystem
    signatures=PackageSignatures{9 version:3, signatures:[${SIG:-aa11}], past signatures:[]}
    pkgFlags=[ SYSTEM HAS_CODE ${FLAGS:-} ]
    privateFlags=[ PRIVATE_FLAG_ACTIVITIES_RESIZE_MODE_RESIZEABLE PRIVILEGED PRODUCT ]
    ${EXTRA:-}
    install permissions:
      android.permission.INSTALL_LOCATION_PROVIDER: granted=true
      android.permission.NETWORK_SCAN: granted=true
      android.permission.${LAST:-WATCH_APPOPS}: granted=true
Hidden system packages:
  Package [com.google.android.gms] (3c4d):
    appId=10270
    codePath=/data/app/~~x/com.google.android.gms-y
    versionCode=1 minSdk=21
    pkgFlags=[ SYSTEM UPDATED_SYSTEM_APP ]
EOF
}
f="$tmp/dump"
dump > "$f"; apex_platform_microg_identity "$f" bb22; ok
dump > "$f"; reject apex_platform_microg_identity "$f" aa11; ok
EXTRA='sharedUser=SharedUserSetting{x com.google.uid.shared/10302}' dump > "$f"; reject apex_platform_microg_identity "$f" bb22; ok
FLAGS=UPDATED_SYSTEM_APP dump > "$f"; reject apex_platform_microg_identity "$f" bb22; ok
LAST=READ_LOGS dump > "$f"; reject apex_platform_microg_identity "$f" bb22; ok
CODE=/apex/com.google.android.gmssystem@2624360/priv-app/PrebuiltGmsCoreVic@362204000 dump > "$f"
reject apex_platform_microg_identity "$f" bb22; ok
VER=362204000 dump > "$f"; reject apex_platform_microg_identity "$f" bb22; ok
dump | sed '/^Hidden/,$d' > "$f"; apex_platform_factory_identity "$f"; ok
FLAGS=UPDATED_SYSTEM_APP dump > "$f"; reject apex_platform_factory_identity "$f"; ok

# ---- package manager log evidence
log="$tmp/log"
good() {
    echo 'PackageManager: Expected better com.google.android.gms but never showed up; reverting to system'
    echo 'PackageManager: System package com.google.android.gms signature changed; retaining data.'
}
good > "$log"; apex_platform_log_check "$log"; ok
{ good; echo 'PackageManager: Destroying com.example.other'; } > "$log"; apex_platform_log_check "$log"; ok
{ good; echo 'PackageManager: Destroying com.google.android.gms data'; } > "$log"; reject apex_platform_log_check "$log"; ok
{ good; echo 'Signature|privileged permissions not in privileged permission allowlist'; } > "$log"; reject apex_platform_log_check "$log"; ok
good | head -1 > "$log"; reject apex_platform_log_check "$log"; ok

# ---- APEX allowlist candidate: stock bytes plus exactly three lines in GMS block
stock="$tmp/stock.xml"; cand="$tmp/cand.xml"
cat > "$stock" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<permissions>
    <privapp-permissions package="com.google.android.gms">
        <permission name="android.permission.ACCESS_CACHE_FILESYSTEM"/>
    </privapp-permissions>
    <privapp-permissions package="com.google.android.other">
    </privapp-permissions>
</permissions>
EOF
sha=$(sha256sum "$stock" | cut -d' ' -f1)
lines='        <permission name="android.permission.INSTALL_LOCATION_PROVIDER"/>\n        <permission name="android.permission.NETWORK_SCAN"/>\n        <permission name="android.permission.WATCH_APPOPS"/>'
awk -v l="$lines" '{print} /ACCESS_CACHE_FILESYSTEM/ {gsub(/\\n/,"\n",l); print l}' "$stock" > "$cand"
apex_platform_xml_candidate_ok "$cand" "$sha"; ok
awk -v l="$lines" '{print} /com.google.android.other/ {gsub(/\\n/,"\n",l); print l}' "$stock" > "$cand"
reject apex_platform_xml_candidate_ok "$cand" "$sha"; ok
awk -v l="$lines" '{print} /ACCESS_CACHE_FILESYSTEM/ {gsub(/\\n/,"\n",l); print l; print "        <permission name=\"android.permission.READ_LOGS\"/>"}' "$stock" > "$cand"
reject apex_platform_xml_candidate_ok "$cand" "$sha"; ok
awk -v l="$lines" '{print} /ACCESS_CACHE_FILESYSTEM/ {gsub(/\\n/,"\n",l); print l; print l}' "$stock" > "$cand"
reject apex_platform_xml_candidate_ok "$cand" "$sha"; ok

# ---- quiescence: GMS UID or open GMS data blocks it
APEX_PROC="$tmp/proc"; mkdir -p "$APEX_PROC/100/fd" "$APEX_PROC/200/fd"
printf 'Name:\tx\nUid:\t0\t0\t0\t0\n' > "$APEX_PROC/100/status"
printf 'Name:\ty\nUid:\t1000\t1000\t1000\t1000\n' > "$APEX_PROC/200/status"
touch "$APEX_PROC/200/fd/3"
link_target=/dev/null
readlink() {
    case "$1" in "$APEX_PROC"/*/fd/*|"$APEX_PROC"/*/cwd) printf '%s\n' "$link_target";; *) command readlink "$@";; esac
}
reject apex_platform_gms_busy; ok
link_target=/data/user_de/0/com.google.android.gms/shared_prefs/x.xml
apex_platform_gms_busy; ok
link_target=/dev/null
printf 'Name:\tz\nUid:\t10270\t10270\t10270\t10270\n' > "$APEX_PROC/100/status"
apex_platform_gms_busy; ok
printf 'Name:\tx\nUid:\t0\t0\t0\t0\n' > "$APEX_PROC/100/status"

# ---- quiesce and start lifecycle
cur_boot=b1; apex_artifact_boot_id() { echo "$cur_boot"; }
echo b1 > "$APEX_COORD_DIR/epoch"
zygote=running; server=111; calls="$tmp/calls"; : > "$calls"
getprop() { case "$1" in init.svc.zygote) echo "$zygote";; *) echo "";; esac; }
pidof() { [ -n "$server" ] && echo "$server"; }
stop() { echo stop >> "$calls"; zygote=stopped; server=""; }
start() { echo start >> "$calls"; zygote=running; server=222; }
timeout() { shift; "$@"; }
pm() { [ "$1" = path ] && echo package:/x/base.apk; }
date() { echo 01-01; }
apex_platform_quiesce; [ "$(cat "$calls")" = stop ]; ok
apex_platform_quiesce; [ "$(cat "$calls")" = stop ]; ok
apex_platform_guard; ok
cur_boot=b2; reject apex_platform_guard; reject apex_platform_quiesce; cur_boot=b1; ok
APEX_SETTLE=3; APEX_START_TIMEOUT=10
apex_platform_start; [ "$(tail -1 "$calls")" = start ] && [ "$(cat "$APEX_COORD_DIR/server.pid")" = 222 ]; ok
: > "$calls"; apex_platform_start; [ ! -s "$calls" ]; ok
# system_server dying during the settle window is a failure, not a retry.
echo 0 > "$tmp/seq"
pidof() { local s; s=$(($(cat "$tmp/seq")+1)); echo "$s" > "$tmp/seq"; [ "$s" -lt 3 ] && echo 300 || echo 301; }
reject apex_platform_start; ok
pidof() { [ -n "$server" ] && echo "$server"; }
reject apex_platform_guard; ok

# ---- parser cache: exact stock while bound, aside (never deleted) when not
APEX_CACHE_ROOT="$tmp/cache"; APEX_BACKING="$tmp/backing.apex"
mkdir -p "$APEX_CACHE_ROOT/0123456789abcdef0123456789abcdef01234567"
entry="$APEX_CACHE_ROOT/0123456789abcdef0123456789abcdef01234567/PrebuiltGmsCoreVic@362204000-528--639838696"
APEX_CODE_VAULT="$tmp/codevault"; mkdir -p "$APEX_CODE_VAULT"
APEX_RENAME="$tmp/rename"; printf '#!/bin/sh\n[ ! -e "$2" ] && mv "$1" "$2"\n' > "$APEX_RENAME"; chmod +x "$APEX_RENAME"
printf 'expected\n' > "$APEX_COORD_DIR/cache.expected"
verify_ok=1; ns_rows=0; zygote=stopped; server=""
apex_stock_cache_verify() { [ "$verify_ok" = 1 ]; }
apex_cache_plan() { [ -e "$entry" ] && echo "$entry"; return 0; }
apex_platform_in_ns() { [ "$2" = _ns-rows ] && echo "$ns_rows"; }
echo stock > "$entry"
apex_platform_cache; [ -e "$entry" ]; ok
verify_ok=0; ns_rows=2; reject apex_platform_cache; [ -e "$entry" ]; ok
ns_rows=0; apex_platform_cache; [ ! -e "$entry" ] && ls "$APEX_CODE_VAULT" | grep -q '^cache[.].*PrebuiltGmsCoreVic'; ok
apex_platform_cache; ok

# ---- namespace-aware unbind: other namespaces first, init last, then zero rows
APEX_TXN_MOUNTINFO=/dev/null
ns_inv='mnt:[1] /proc/1/task/1/ns/mnt
mnt:[7] /proc/700/fd/9
mnt:[5] /proc/500/task/500/ns/mnt'
apex_ns_inventory() { printf '%s\n' "$ns_inv"; }
readlink() { if [ "$1" = /proc/1/ns/mnt ]; then echo 'mnt:[1]'; else command readlink "$@"; fi; }
remaining_rows=0
apex_platform_in_ns() { echo "$1 $2" >> "$calls"; [ "$2" != _ns-rows ] || echo "$remaining_rows"; }
: > "$calls"; apex_platform_unbind
grep -v _ns-rows "$calls" | head -3 | tr '\n' ';' | grep -qx '/proc/700/fd/9 _ns-undo;/proc/500/task/500/ns/mnt _ns-undo;/proc/1/ns/mnt _init-undo;'; ok
! grep -q '^/proc/1/task/1/ns/mnt _ns-undo' "$calls"; ok
remaining_rows=1; reject apex_platform_unbind; remaining_rows=0; ok
apex_ns_inventory() { return 1; }; reject apex_platform_unbind; ok

# ---- reinstall through PackageInstaller sessions from verified copies
APEX_COORD_DIR="$tmp/coord"
printf 'installer=com.android.vending\n' > "$APEX_COORD_DIR/context"
fixture_apks=""; for i in 1 2 3; do printf 'apk%s' "$i" > "$tmp/$i.apk"; fixture_apks="$fixture_apks$tmp/$i.apk
"; done
APEX_BACKUP="$tmp/backup"
apex_stock_update_paths() { printf '%s' "$fixture_apks"; }
echo 0 > "$tmp/stock_ok"; apex_platform_verify_stock() { [ "$(cat "$tmp/stock_ok")" = 1 ]; }
write_fail=0
pm() {
    echo "pm $*" >> "$calls"
    case "$1" in
        install-create) echo 'Success: created install session [4242]';;
        install-write) cat > /dev/null; [ "$write_fail" = 0 ];;
        install-commit) echo 1 > "$tmp/stock_ok"; echo Success;;
        install-abandon) :;;
    esac
}
: > "$calls"; apex_platform_reinstall
grep -qx 'pm install-create -r --user 0 -i com.android.vending' "$calls"
[ "$(grep -c '^pm install-write -S 4 4242 ' "$calls")" = 3 ] && grep -qx 'pm install-commit 4242' "$calls"; ok
: > "$calls"; apex_platform_reinstall; [ ! -s "$calls" ]; ok
echo 0 > "$tmp/stock_ok"; write_fail=1; : > "$calls"; reject apex_platform_reinstall
grep -qx 'pm install-abandon 4242' "$calls" && ! grep -q install-commit "$calls"; ok
printf 'installer=org.example.store\n' > "$APEX_COORD_DIR/context"; write_fail=0
: > "$calls"; reject apex_platform_reinstall; ! grep -q install-create "$calls"; ok

# ---- per-namespace undo: views without the APEX are skipped, init is journaled
APEX_TXN="$tmp/degoogle-txn.x"
printf 'stage_dev=254:74\nstock_apk_id=1:2:3\nstock_xml_id=1:3:4\n' > "$APEX_COORD_DIR/context"
APEX_GMS_TARGET="$tmp/absent.apk"; APEX_XML_TARGET="$tmp/absent.xml"
apex_ns_undo_one() { echo "undo $2" >> "$calls"; }
apex_txn_undo() { echo "journal $2" >> "$calls"; }
apex_txn_row() { echo ""; }
: > "$calls"; apex_platform_undo_here other; [ ! -s "$calls" ]; ok
touch "$APEX_GMS_TARGET"; apex_platform_undo_here other; grep -qx "undo $APEX_GMS_TARGET" "$calls"; ok
apex_txn_row() { [ "$1" = "$APEX_GMS_TARGET" ] && echo '1 254:74 /adb/x ro'; return 0; }
: > "$calls"; apex_platform_undo_here init
grep -qx "journal $APEX_GMS_TARGET" "$calls" && grep -qx "undo $APEX_XML_TARGET" "$calls"; ok
apex_txn_row() { return 1; }; reject apex_platform_undo_here other; ok

# ---- GSF/Store identity survives a framework restart (object hash ignored)
APEX_COORD_DIR="$tmp/coord"
idump() {
    printf '  Package [%s] (%s):\n    appId=%s\n    codePath=/product/priv-app/X\n' "$1" "$2" "$3"
    printf '    signatures=PackageSignatures{%s version:3, signatures:[%s], past signatures:[]}\n' "$2" "$4"
    printf '    pkgFlags=[ SYSTEM ]\n'
}
for p in com.android.vending com.google.android.gsf; do idump "$p" 1a2b 10277 cafe > "$tmp/base.$p"; apex_platform_identity_lines "$tmp/base.$p" > "$APEX_COORD_DIR/identity.$p"; done
other_sig=cafe
apex_platform_dump() { idump "$1" 9f9f 10277 "$other_sig" > "$2"; }
apex_platform_others_unchanged; ok
other_sig=beef; reject apex_platform_others_unchanged; ok

# ---- account evidence is recorded, never silently ignored
printf 'accounts=2\n' > "$APEX_COORD_DIR/context"; : > "$APEX_COORD_DIR/events"
dumpsys() { [ "$1" = account ] && printf '  Account {name=a, type=com.google}\n  Account {name=b, type=%s}\n' "$acct_type"; }
acct_type=com.google; apex_platform_accounts_ok; [ ! -s "$APEX_COORD_DIR/events" ]; ok
acct_type=com.example; reject apex_platform_accounts_ok; grep -qx 'ACCOUNTS_CHANGED expected=2 observed=1' "$APEX_COORD_DIR/events"; ok

# ---- data return: never-moved class must still be the live stock directory
APEX_CE_VAULT="$tmp/cevault"; APEX_DE_VAULT="$tmp/devault"; mkdir -p "$APEX_CE_VAULT" "$APEX_DE_VAULT"
apex_data_plan_path() { printf '%s/live.%s\n' "$tmp" "$1"; }
mkdir -p "$tmp/live.ce" "$tmp/live.de"
apex_platform_accounts_ok() { return 0; }; apex_platform_others_unchanged() { return 0; }
rm -f "$APEX_COORD_DIR"/ce.* "$APEX_COORD_DIR"/de.*
apex_platform_verify_return; ok
mkdir "$APEX_DE_VAULT/com.google.android.gms"; reject apex_platform_verify_return; ok

echo "PASS: $n platform adapter fixture checks"
