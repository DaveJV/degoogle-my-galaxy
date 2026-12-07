#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-relocation.sh
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/src"
id=$(apex_data_identity "$tmp/src")
[ "$(apex_data_location "$tmp/src" "$tmp/dst" "$id")" = SOURCE ]
mv "$tmp/src" "$tmp/dst"
[ "$(apex_data_location "$tmp/src" "$tmp/dst" "$id")" = VAULT ]
mkdir "$tmp/src"
reject apex_data_location "$tmp/src" "$tmp/dst" "$id"
rmdir "$tmp/src"
reject apex_data_location "$tmp/src" "$tmp/dst" "$id.invalid"
mv "$tmp/dst" "$tmp/src"
[ "$(apex_data_location "$tmp/src" "$tmp/dst" "$id")" = SOURCE ]
reject apex_data_location "$tmp/src" "$tmp/dst" ''
reject apex_data_identity "$tmp/missing"

echo '7 relocation identity checks passed'


# Exercise move and return with disposable fixture paths. Mock only the
# platform-specific path lookup, policy query and ownership verification.
. tools/apex-data-preservation.sh
reject apex_data_move ce com.example.other 10001 missing missing missing missing
reject apex_data_return ce com.example.other missing missing missing missing
mkdir "$tmp/user" "$tmp/misc" "$tmp/misc/degoogle-apex.test" "$tmp/journal"
pkg=com.google.android.gms
fixture_src="$tmp/user/$pkg"
vault="$tmp/misc/degoogle-apex.test"
dst="$vault/$pkg"
journal="$tmp/journal"
mkdir "$fixture_src"
printf test > "$fixture_src/sentinel"
original=$(apex_data_identity "$fixture_src")
apex_data_plan_path() { printf '%s\n' "$fixture_src"; }
apex_data_vault_parent() { printf '%s\n' "$tmp/misc"; }
apex_data_plan() { return 0; }
apex_data_policy() { printf '000104000123456789abcdef\n'; }
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
cat > "$tmp/rename" <<'EOF'
#!/bin/sh
[ ! -e "$2" ] && [ ! -L "$2" ] && mv "$1" "$2"
EOF
chmod +x "$tmp/rename"
apex_data_move ce "$pkg" 10001 mock "$tmp/rename" "$vault" "$journal"
[ "$(apex_data_identity "$dst")" = "$original" ]
grep -qx state=PRESERVED "$journal/ce.$pkg"
mkdir "$fixture_src"
reject apex_data_return ce "$pkg" mock "$tmp/rename" "$vault" "$journal"
[ "$(cat "$dst/sentinel")" = test ]
rmdir "$fixture_src"
apex_data_return ce "$pkg" mock "$tmp/rename" "$vault" "$journal"
[ "$(apex_data_identity "$fixture_src")" = "$original" ]
[ "$(cat "$fixture_src/sentinel")" = test ]
grep -qx state=RETURNED "$journal/ce.$pkg"
apex_data_return ce "$pkg" mock "$tmp/rename" "$vault" "$journal"
reject apex_data_move ce "$pkg" 10001 mock "$tmp/rename" "$vault" "$journal"
echo 'Move/return, conflict and retry fixture checks passed'
