#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-code-plan.sh
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
g=/data/app/~~abc==/com.google.android.gms-xyz==
s=/data/app/~~def==/com.android.vending-uvw==
paths="$(printf '%s\n%s' "$g/base.apk" "$g/split_test.apk")"
[ "$(apex_code_dir com.google.android.gms "$paths")" = "$g" ]
[ "$(apex_code_dir com.android.vending "$s/base.apk")" = "$s" ]
reject apex_code_dir com.google.android.gms "$s/base.apk"
reject apex_code_dir com.google.android.gms "$g/split_test.apk"
reject apex_code_dir com.google.android.gms "$(printf '%s\n%s' "$g/base.apk" "$g/base.apk")"
reject apex_code_dir com.google.android.gms "$(printf '%s\n%s' "$g/base.apk" "$s/split_test.apk")"
reject apex_code_dir com.google.android.gms "/data/app/../com.google.android.gms-xyz/base.apk"
reject apex_code_dir com.google.android.gms "$g/other.apk"
reject apex_code_dir com.google.android.gsf "$g/base.apk"
apex_cache_name 'PrebuiltGmsCoreVic@362204000-528--639838696'
apex_cache_name 'Phonesky-16-974646576'
reject apex_cache_name 'Phonesky-16-974646576.bak'
reject apex_cache_name 'GoogleServicesFramework-16-96274570'
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tmp="$(realpath "$tmp")"
d="$tmp/0123456789abcdef0123456789abcdef01234567"
mkdir "$d"
touch "$d/Phonesky-16-974646576" "$d/PrebuiltGmsCoreVic@362204000-528--639838696" "$d/GoogleServicesFramework-16-96274570"
out="$(apex_cache_plan "$tmp")"
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2 ]
case "$out" in *GoogleServicesFramework*) exit 1;; esac
touch "$d/Phonesky-unexpected"
reject apex_cache_plan "$tmp"
rm "$d/Phonesky-unexpected"
mkdir "$tmp/unrecognized"
reject apex_cache_plan "$tmp"
echo 'PASS: update code path and scoped cache planning fixtures'
