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


# Existing code backup must be revalidated against current contents.
mkdir "$tmp/backup"
printf one > "$tmp/live1"
printf two > "$tmp/live2"
command cp "$tmp/live1" "$tmp/backup/1.apk"
command cp "$tmp/live2" "$tmp/backup/2.apk"
printf '1.apk\t%s\t%s\n2.apk\t%s\t%s\n' "$(apex_pkg_hash "$tmp/live1")" "$tmp/live1" "$(apex_pkg_hash "$tmp/live2")" "$tmp/live2" > "$tmp/backup/apks.tsv"
paths="$(printf '%s\n%s' "$tmp/live1" "$tmp/live2")"
apex_pkg_verify_copies "$tmp/backup" "$paths"
reject apex_pkg_verify_copies "$tmp/backup" "$tmp/live1"
printf corrupt >> "$tmp/backup/2.apk"
reject apex_pkg_verify_copies "$tmp/backup" "$paths"
command cp "$tmp/live2" "$tmp/backup/2.apk"
printf updated >> "$tmp/live2"
reject apex_pkg_verify_copies "$tmp/backup" "$paths"
printf two > "$tmp/live2"
printf 'extra\n' >> "$tmp/backup/apks.tsv"
reject apex_pkg_verify_copies "$tmp/backup" "$paths"
echo '5 backup freshness checks passed'


# Android dumpsys package can exceed Linux's maximum length for one argv.
# Verify the exact capture/compare path using a large fixture, not a shell
# variable passed to an external printf. No real Android paths are touched.
fixture="$tmp/full"
pkg=com.google.android.gms
mkdir -p "$fixture/$pkg"
printf 'stock' > "$fixture/live.apk"
command cp "$fixture/live.apk" "$fixture/$pkg/1.apk"
printf '1.apk\t%s\t%s\n' "$(apex_pkg_hash "$fixture/live.apk")" "$fixture/live.apk" > "$fixture/$pkg/apks.tsv"
printf 'APK_BACKUP_VERIFIED\n' > "$fixture/$pkg/complete"
printf '    appId=10270\n    versionCode=123\n' > "$fixture/$pkg/identity.before"
command cp "$fixture/$pkg/identity.before" "$fixture/$pkg/identity.after"
{
    printf '  Package [%s]\n' "$pkg"
    cat "$fixture/$pkg/identity.before"
    awk 'BEGIN { for (i=0;i<20000;i++) print "  unrelated package dump metadata" }'
} > "$fixture/dump"
stat() {
    if [ "$1" = -c ] && [ "$2" = '%u:%g:%a' ]; then printf '0:0:700\n'; else command stat "$@"; fi
}
timeout() {
    case "$2:$3" in
        pm:path) printf 'package:%s\n' "$fixture/live.apk";;
        dumpsys:package) cat "$fixture/dump";;
        *) return 1;;
    esac
}
apex_pkg_paths() {
    [ "$1" = com.google.android.gms ] && [ "$2" = "package:$fixture/live.apk" ] || return 1
    printf '%s\n' "$fixture/live.apk"
}
apex_pkg_verify_snapshot "$pkg" "$fixture"
printf '    appId=99999\n' >> "$fixture/dump"
reject apex_pkg_verify_snapshot "$pkg" "$fixture"
echo 'PASS: oversized package dump and stale identity regression'
