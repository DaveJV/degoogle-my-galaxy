#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-package-state.sh
p=com.google.android.gms
a=/data/app/~~abc/com.google.android.gms-xyz==/base.apk
b=/data/app/~~abc/com.google.android.gms-xyz==/split_config.arm64_v8a.apk
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }
[ "$(apex_pkg_paths "$p" "$(printf 'package:%s\npackage:%s' "$a" "$b")")" = "$(printf '%s\n%s' "$a" "$b")" ]
reject apex_pkg_paths "$p" "$(printf 'package:%s\npackage:%s' "$a" "$a")"
reject apex_pkg_paths "$p" 'Error: package missing'
reject apex_pkg_paths "$p" 'package:/data/app/../system/base.apk'
reject apex_pkg_paths "$p" 'package:/system/framework/framework-res.apk'
reject apex_pkg_paths "$p" 'package:/data/app/path with space/base.apk'
reject apex_pkg_paths "$p" 'package:/data/app//base.apk'
reject apex_pkg_paths com.example.bad "package:$a"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf payload > "$tmp/src"
[ "$(apex_pkg_copy "$tmp/src" "$tmp/dest")" = "$(apex_pkg_hash "$tmp/src")" ]
reject apex_pkg_copy "$tmp/src" "$tmp/dest"
reject apex_pkg_copy "$tmp/missing" "$tmp/another"
cp() { command cp "$@"; printf corrupt >> "$2"; }
reject apex_pkg_copy "$tmp/src" "$tmp/corrupt"
echo '12 package-state checks passed'
