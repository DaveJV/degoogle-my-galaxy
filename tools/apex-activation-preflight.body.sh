# Read-only activation planning. Concatenate the reviewed libraries before use.
# This is a diagnostic, not authorization to stop or mutate Android.
set -eu
die() { echo "FAIL: $*" >&2; exit 1; }
[ "$#" = 2 ] || die "usage: preflight <verified-apk-backup-directory> <verified-policy-helper>"
backup="$1"; policy="$2"
[ "$(id -u)" = 0 ] && [ "$(getenforce)" = Enforcing ] || die "root and enforcing SELinux required"
[ "$(getprop ro.build.fingerprint)" = samsung/e3qcsx/e3q:17/CP2A.260605.016/S928WVLU6EZIF:user/release-keys ] || die "unvalidated firmware"
case "$backup" in /data/adb/degoogle-apex-backup.*) ;; *) die "invalid backup path";; esac
[ "${backup%/*}" = /data/adb ] && apex_data_private "$backup" || die "invalid backup directory"
[ "$(cat "$backup/complete")" = APK_BACKUP_PROBE_COMPLETE ] || die "incomplete APK backup"
[ "$(cat "$backup/fingerprint")" = "$(getprop ro.build.fingerprint)" ] || die "backup firmware differs"
boot="$(cat /proc/sys/kernel/random/boot_id)" || die "missing boot identity"
users="$(timeout 20 pm list users)" || die "user enumeration failed"
[ "$(printf '%s\n' "$users" | grep -c 'UserInfo{')" = 1 ] && printf '%s\n' "$users" | grep -q 'UserInfo{0:' || die "additional users or profiles are unsupported"
echo 'PASS: owner-only user configuration'
for pkg in com.google.android.gms com.android.vending com.google.android.gsf; do
    apex_pkg_verify_snapshot "$pkg" "$backup" || die "stock backup is stale or incomplete: $pkg"
    echo "PASS: current stock APK backup and package identity: $pkg"
done
for pkg in com.google.android.gms com.android.vending; do
    raw="$(timeout 20 pm path "$pkg")" || die "package query failed"
    paths="$(apex_pkg_paths "$pkg" "$raw")" || die "bad package paths"
    code="$(apex_code_validate "$pkg" "$paths" /data/adb "$policy")" || die "code vault policy or path mismatch: $pkg"
    info="$(timeout 30 dumpsys package "$pkg" | grep -E "^[[:space:]]*(appId=|sharedUser=)")" || die "package identity query failed"
    appids="$(printf '%s\n' "$info" | sed -n 's/^[[:space:]]*appId=//p' | sort -u)"
    case "$appids" in ''|*[!0-9]*) die "ambiguous appId: $pkg";; esac
    if printf '%s\n' "$info" | grep -q '^[[:space:]]*sharedUser='; then die "shared UID layout unsupported: $pkg"; fi
    for cls in ce de; do
        apex_data_plan "$cls" "$pkg" "$appids" "$policy" >/dev/null || die "data policy/owner mismatch: $pkg $cls"
    done
    echo "PASS: $pkg appId $appids, update code and both data encryption policies"
done
caches="$(apex_cache_plan /data/system/package_cache)" || die "unexpected cache layout"
[ -n "$caches" ] || die "no target parser caches found; review layout"
printf '%s\n' "$caches" | while IFS= read -r f; do
    [ "$(stat -c '%u:%g:%a' "$f")" = 1000:1000:600 ] || die "unexpected cache metadata"
    echo "PASS: targeted cache ${f##*/}"
done
[ "$boot" = "$(cat /proc/sys/kernel/random/boot_id)" ] || die "boot changed during planning"
echo 'PASS: read-only activation preflight; GSF untouched; no package or cache mutation'
echo 'NOTE: framework quiescence, namespace propagation, activation and stock return are not authorized by this result.'
