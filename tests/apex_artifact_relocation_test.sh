#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-relocation.sh
. tools/apex-code-plan.sh
. tools/apex-artifact-relocation.sh
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
[ "$(apex_artifact_key code /data/app/~~abc/com.google.android.gms-def com.google.android.gms)" = code.com.google.android.gms ]
reject apex_artifact_key code /data/app/~~abc/com.google.android.gms-def com.android.vending
reject apex_artifact_key cache /data/system/package_cache/0123456789abcdef0123456789abcdef01234567/Phonesky-16-123 ''
reject apex_artifact_key cache /data/system/package_cache/0123456789abcdef0123456789abcdef01234567/GoogleServicesFramework-16-123 ''
reject apex_artifact_key cache /data/system/package_cache/../Phonesky-16-123 ''
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tmp="$(realpath "$tmp")"
mkdir "$tmp/live" "$tmp/vault"
fixture_src="$tmp/live/gms"
fixture_vault="$tmp/vault"
mkdir "$fixture_src"
printf stock > "$fixture_src/base.apk"
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
apex_artifact_vault() { [ "$1" = "$fixture_vault" ]; }
apex_artifact_key() { [ "$1" = code ] && [ "$2" = "$fixture_src" ] && [ "$3" = com.google.android.gms ] || return 1; printf 'code.gms\n'; }
apex_code_validate() { printf '%s\n' "$fixture_src"; }
apex_data_policy() { printf '000104000123456789abcdef\n'; }
apex_artifact_identity() {
    [ ! -L "$1" ] && { [ -d "$1" ] || [ -f "$1" ]; } || return 1
    printf '%s:fixture_label\n' "$(stat -c '%d:%i:%u:%g:%a' "$1")"
}
fixture_boot=12345678-1234-1234-1234-123456789abc
apex_artifact_boot_id() { echo "$fixture_boot"; }
guard() { [ ! -e "$tmp/blocked" ]; }
cat > "$tmp/rename" <<'EOF'
#!/bin/sh
[ ! -e "$2" ] && [ ! -L "$2" ] && mv "$1" "$2"
EOF
chmod +x "$tmp/rename"
args=(code "$fixture_src" com.google.android.gms "$fixture_vault" "$tmp/rename" "$tmp/rename" guard)
id="$(apex_artifact_identity "$fixture_src")"
touch "$tmp/blocked"
reject apex_artifact_move "${args[@]}" "$fixture_src/base.apk"
rm "$tmp/blocked"
apex_artifact_move "${args[@]}" "$fixture_src/base.apk"
[ "$(apex_artifact_identity "$fixture_vault/code.gms")" = "$id" ]
grep -qx state=PRESERVED "$fixture_vault/code.gms.journal"
mkdir "$fixture_src"
reject apex_artifact_return_before_scan "${args[@]}"
rmdir "$fixture_src"
sed -i 's/^state=PRESERVED$/state=MOVE_INTENT/' "$fixture_vault/code.gms.journal"
apex_artifact_return_before_scan "${args[@]}"
[ "$(apex_artifact_identity "$fixture_src")" = "$id" ]
[ "$(cat "$fixture_src/base.apk")" = stock ]
grep -qx state=RETURNED "$fixture_vault/code.gms.journal"
apex_artifact_return_before_scan "${args[@]}"
reject apex_artifact_move "${args[@]}" "$fixture_src/base.apk"
fixture_boot=aaaaaaaa-1234-1234-1234-123456789abc
reject apex_artifact_return_before_scan "${args[@]}"
reject apex_artifact_fence_start "$fixture_vault"
fixture_boot=12345678-1234-1234-1234-123456789abc
apex_artifact_fence_start "$fixture_vault"
reject apex_artifact_return_before_scan "${args[@]}"
reject apex_artifact_fence_start "$fixture_vault"
echo 'PASS: scoped paths, guard, interruption, conflict, exact return and start fence'
