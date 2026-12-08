#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-package-state.sh
. tools/apex-code-plan.sh
. tools/apex-stock-update-plan.sh
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
printf 'APK_BACKUP_VERIFIED\n' > "$tmp/complete"
printf stock > "$tmp/identity.before"
cp "$tmp/identity.before" "$tmp/identity.after"
code=/data/app/~~abc==/com.google.android.gms-def==
for n in $(seq 1 12); do
    printf 'fixture %s' "$n" > "$tmp/$n.apk"
    if [ "$n" = 1 ]; then name=base.apk; else name="split_$n.apk"; fi
    printf '%s.apk\t%s\t%s/%s\n' "$n" "$(apex_pkg_hash "$tmp/$n.apk")" "$code" "$name"
done > "$tmp/apks.tsv"
[ "$(apex_stock_update_manifest "$tmp" | wc -l | tr -d ' ')" = 12 ]
cp "$tmp/12.apk" "$tmp/saved"
printf corrupt > "$tmp/12.apk"
reject apex_stock_update_manifest "$tmp"
mv "$tmp/saved" "$tmp/12.apk"
cp "$tmp/apks.tsv" "$tmp/manifest.saved"
sed -i 's/com.google.android.gms-def==/com.android.vending-def==/' "$tmp/apks.tsv"
reject apex_stock_update_manifest "$tmp"
cp "$tmp/manifest.saved" "$tmp/apks.tsv"
sed -i 's/split_12.apk/split_11.apk/' "$tmp/apks.tsv"
reject apex_stock_update_manifest "$tmp"
cp "$tmp/manifest.saved" "$tmp/apks.tsv"
sed -i '$d' "$tmp/apks.tsv"
reject apex_stock_update_manifest "$tmp"
cp "$tmp/manifest.saved" "$tmp/apks.tsv"
printf changed > "$tmp/identity.after"
reject apex_stock_update_manifest "$tmp"
echo 'PASS: verified restore APK set, corrupt backup, wrong package, duplicate split, incomplete manifest and changed identity'
