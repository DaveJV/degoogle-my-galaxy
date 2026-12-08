#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-preservation.sh
. tools/apex-data-relocation.sh
. tools/apex-data-batch.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp"/{ce,de}/{user,misc/degoogle-apex.test} "$tmp/journal"
fixture_ce="$tmp/ce/misc/degoogle-apex.test"
fixture_de="$tmp/de/misc/degoogle-apex.test"
fixture_journal="$tmp/journal"
for c in ce de; do
    for p in com.google.android.gms com.android.vending com.google.android.gsf; do
        mkdir "$tmp/$c/user/$p"
        printf '%s/%s\n' "$c" "$p" > "$tmp/$c/user/$p/sentinel"
    done
done
apex_data_plan_path() { printf '%s/%s/user/%s\n' "$tmp" "$1" "$3"; }
apex_data_vault_parent() { printf '%s/%s/misc\n' "$tmp" "$1"; }
apex_data_plan() { [ "$3" -ge 10000 ]; }
apex_data_policy() { printf '000104000123456789abcdef\n'; }
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
guard() { [ ! -e "$tmp/guard-fail" ]; }
cat > "$tmp/rename" <<'EOF'
#!/bin/sh
if [ -e "$FIXTURE_ROOT/fail" ]; then
    case "$1:$2" in */de/user/com.google.android.gms:*/degoogle-apex.test/com.google.android.gms) exit 1;; esac
fi
[ ! -e "$2" ] && [ ! -L "$2" ] && mv "$1" "$2"
EOF
chmod +x "$tmp/rename"
export FIXTURE_ROOT="$tmp"
args=("$tmp/rename" "$tmp/rename" "$fixture_ce" "$fixture_de" "$fixture_journal" guard)
check_source() {
    for c in ce de; do
        for p in com.google.android.gms com.android.vending com.google.android.gsf; do
            [ "$(cat "$tmp/$c/user/$p/sentinel")" = "$c/$p" ]
        done
    done
}
touch "$tmp/guard-fail"
rc=0; apex_batch_move "${args[@]}" 10001 || rc=$?
[ "$rc" = 1 ]
check_source
rm "$tmp/guard-fail"
touch "$tmp/fail"
rc=0; apex_batch_move "${args[@]}" 10001 || rc=$?
[ "$rc" = 1 ]
check_source
grep -qx state=RETURNED "$fixture_journal/ce.com.google.android.gms"
rm "$tmp/fail" "$fixture_journal/"*
apex_batch_move "${args[@]}" 10001
for c in ce de; do
    for p in com.google.android.gms; do
        [ "$(cat "$tmp/$c/misc/degoogle-apex.test/$p/sentinel")" = "$c/$p" ]
        [ ! -e "$tmp/$c/user/$p" ]
    done
    for p in com.google.android.gsf com.android.vending; do
        [ "$(cat "$tmp/$c/user/$p/sentinel")" = "$c/$p" ]
        [ ! -e "$tmp/$c/misc/degoogle-apex.test/$p" ]
        [ ! -e "$fixture_journal/$c.$p" ]
    done
done
mkdir "$tmp/de/user/com.google.android.gms"
rc=0; apex_batch_return "${args[@]}" || rc=$?
[ "$rc" = 1 ]
[ -f "$fixture_de/com.google.android.gms/sentinel" ]
rmdir "$tmp/de/user/com.google.android.gms"
apex_batch_return "${args[@]}"
check_source
apex_batch_return "${args[@]}"
echo 'PASS: guard, partial failure rollback, two-directory move, Store and GSF untouched, conflict and idempotent recovery'
