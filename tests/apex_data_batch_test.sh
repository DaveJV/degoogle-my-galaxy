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
    case "$1:$2" in */user/com.android.vending:*/degoogle-apex.test/com.android.vending) exit 1;; esac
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
rc=0; apex_batch_move "${args[@]}" 10001 10002 || rc=$?
[ "$rc" = 1 ]
check_source
rm "$tmp/guard-fail"
touch "$tmp/fail"
rc=0; apex_batch_move "${args[@]}" 10001 10002 || rc=$?
[ "$rc" = 1 ]
check_source
grep -qx state=RETURNED "$fixture_journal/ce.com.google.android.gms"
rm "$tmp/fail" "$fixture_journal/"*
apex_batch_move "${args[@]}" 10001 10002
for c in ce de; do
    for p in com.google.android.gms com.android.vending; do
        [ "$(cat "$tmp/$c/misc/degoogle-apex.test/$p/sentinel")" = "$c/$p" ]
        [ ! -e "$tmp/$c/user/$p" ]
    done
    [ "$(cat "$tmp/$c/user/com.google.android.gsf/sentinel")" = "$c/com.google.android.gsf" ]
    [ ! -e "$tmp/$c/misc/degoogle-apex.test/com.google.android.gsf" ]
    [ ! -e "$fixture_journal/$c.com.google.android.gsf" ]
done
mkdir "$tmp/de/user/com.android.vending"
rc=0; apex_batch_return "${args[@]}" || rc=$?
[ "$rc" = 1 ]
[ -f "$fixture_de/com.android.vending/sentinel" ]
rmdir "$tmp/de/user/com.android.vending"
apex_batch_return "${args[@]}"
check_source
apex_batch_return "${args[@]}"
echo 'PASS: guard, partial failure rollback, four-directory move, GSF untouched, conflict and idempotent recovery'
