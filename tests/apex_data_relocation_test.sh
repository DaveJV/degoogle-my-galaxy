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
reject apex_data_move ce com.example.other 10001 missing missing missing missing
echo '8 relocation recovery checks passed'
