#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-preservation.sh
reject() { if "$@"; then echo "unexpected success" >&2; exit 1; fi; }
[ "$(apex_data_plan_path ce 0 com.google.android.gms)" = /data/user/0/com.google.android.gms ]
[ "$(apex_data_plan_path de 0 com.android.vending)" = /data/user_de/0/com.android.vending ]
reject apex_data_plan_path ce 10 com.google.android.gms
reject apex_data_plan_path ce 0 com.example.other
reject apex_data_plan_path '../' 0 com.google.android.gms
[ "$(apex_data_vault_parent ce 0)" = /data/misc_ce/0 ]
[ "$(apex_data_vault_parent de 0)" = /data/misc_de/0 ]
reject apex_data_vault_parent ce 10
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/helper" <<'EOF'
#!/bin/sh
printf '%s\n' "${POLICY:-}"
EOF
chmod +x "$tmp/helper"
export POLICY=000104000123456789abcdef
[ "$(apex_data_policy "$tmp/helper" "$tmp")" = "$POLICY" ]
POLICY=unknown; reject apex_data_policy "$tmp/helper" "$tmp"
POLICY=; reject apex_data_policy "$tmp/helper" "$tmp"
reject apex_data_policy "$tmp/missing" "$tmp"
echo '12 data-preservation preflight checks passed'
