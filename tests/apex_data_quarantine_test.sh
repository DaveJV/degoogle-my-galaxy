#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-preservation.sh
. tools/apex-data-relocation.sh
. tools/apex-data-quarantine.sh
reject() { if "$@"; then echo 'unexpected success' >&2; exit 1; fi; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/user" "$tmp/misc/degoogle-apex.test" "$tmp/journal"
pkg=com.google.android.gms
fixture_src="$tmp/user/$pkg"
vault="$tmp/misc/degoogle-apex.test"
journal="$tmp/journal"
apex_data_plan_path() { printf '%s\n' "$fixture_src"; }
apex_data_vault_parent() { printf '%s\n' "$tmp/misc"; }
apex_data_plan() { [ "$3" = 10270 ] && [ -d "$fixture_src" ]; }
apex_data_policy() { printf '000104000123456789abcdef\n'; }
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
guard() { [ ! -e "$tmp/blocked" ]; }
cat > "$tmp/rename" <<'EOF'
#!/bin/sh
[ ! -e "$2" ] && [ ! -L "$2" ] && mv "$1" "$2"
EOF
chmod +x "$tmp/rename"
args=(10270 "$tmp/rename" "$tmp/rename" "$vault" "$journal" guard)
mkdir "$fixture_src"
printf original > "$fixture_src/sentinel"
original="$(apex_data_identity "$fixture_src")"
reject apex_data_quarantine ce microg "${args[@]}"
apex_data_move ce "$pkg" 10270 "$tmp/rename" "$tmp/rename" "$vault" "$journal"
apex_data_quarantine ce microg "${args[@]}"
mkdir "$fixture_src"
printf replacement > "$fixture_src/sentinel"
replacement="$(apex_data_identity "$fixture_src")"
touch "$tmp/blocked"
reject apex_data_quarantine ce microg "${args[@]}"
rm "$tmp/blocked"
apex_data_quarantine ce microg "${args[@]}"
[ "$(apex_data_identity "$vault/$pkg.microg")" = "$replacement" ]
[ "$(apex_data_identity "$vault/$pkg")" = "$original" ]
apex_data_quarantine ce microg "${args[@]}"
sed -i 's/^state=PRESERVED$/state=MOVE_INTENT/' "$journal/ce.$pkg.microg"
apex_data_quarantine ce microg "${args[@]}"
mkdir "$fixture_src"
printf new-stock > "$fixture_src/sentinel"
reject apex_data_quarantine ce microg "${args[@]}"
reject apex_data_quarantine ce unknown "${args[@]}"
apex_data_quarantine ce stock "${args[@]}"
apex_data_return ce "$pkg" "$tmp/rename" "$tmp/rename" "$vault" "$journal"
[ "$(cat "$fixture_src/sentinel")" = original ]
[ "$(apex_data_identity "$fixture_src")" = "$original" ]
[ "$(cat "$vault/$pkg.microg/sentinel")" = replacement ]
[ "$(cat "$vault/$pkg.stock/sentinel")" = new-stock ]
reject apex_data_quarantine ce stock "${args[@]}"
echo 'PASS: independent stock and microG data slots, interrupted move, conflict and exact original inode return'
