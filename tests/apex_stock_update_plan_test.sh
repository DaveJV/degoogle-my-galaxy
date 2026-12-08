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

# Verify the real parser against synthetic package blocks, including a
# hidden system package which must never satisfy the active package gate.
cat > "$tmp/dump" <<'EOF'
Packages:
  Package [com.google.android.gms] (abc):
    appId=10270
    versionCode=264633035 minSdk=35 targetSdk=37
    pkgFlags=[ SYSTEM HAS_CODE UPDATED_SYSTEM_APP ]
Hidden system packages:
  Package [com.google.android.gms] (def):
    appId=10270
    versionCode=262436035 minSdk=35 targetSdk=37
    pkgFlags=[ SYSTEM HAS_CODE ]
EOF
apex_stock_update_identity "$tmp/dump" 10270 264633035
reject apex_stock_update_identity "$tmp/dump" 10271 264633035
reject apex_stock_update_identity "$tmp/dump" 10270 262436035
sed -i '0,/UPDATED_SYSTEM_APP/s/UPDATED_SYSTEM_APP/OTHER/' "$tmp/dump"
reject apex_stock_update_identity "$tmp/dump" 10270 264633035
sed -i '0,/OTHER/s/OTHER/UPDATED_SYSTEM_APP/' "$tmp/dump"
sed -i '0,/appId=10270/s/appId=10270/appId=10270\n    sharedUser=bad/' "$tmp/dump"
reject apex_stock_update_identity "$tmp/dump" 10270 264633035

# Fixture directories substitute only the Android-specific path validator.
cp "$tmp/identity.before" "$tmp/identity.after"
mkdir "$tmp/reinstalled"
for n in $(seq 1 12); do
    if [ "$n" = 1 ]; then name=base.apk; else name="split_$n.apk"; fi
    cp "$tmp/$n.apk" "$tmp/reinstalled/$name"
done
apex_code_dir() { printf '%s\n' "$tmp/reinstalled"; }
paths="$(find "$tmp/reinstalled" -type f | sort)"
apex_stock_update_verify_files "$tmp" "$paths"
printf wrong > "$tmp/reinstalled/base.apk"
reject apex_stock_update_verify_files "$tmp" "$paths"
cp "$tmp/1.apk" "$tmp/reinstalled/base.apk"
reject apex_stock_update_verify_files "$tmp" "$(printf '%s\n' "$paths" | sed '$d')"
echo 'PASS: restored split hashes, new code path, active UID, version and system update flags'
