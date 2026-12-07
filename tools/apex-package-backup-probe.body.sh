# Device probe body; prepend tools/apex-package-state.sh for distribution.
set -eu
die() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 0 ] || die "unexpected arguments"
[ "$(id -u)" = 0 ] || die "root required"
[ "$(getenforce)" = Enforcing ] || die "SELinux must be enforcing"
[ "$(getprop ro.build.fingerprint)" = samsung/e3qcsx/e3q:17/CP2A.260605.016/S928WVLU6EZIF:user/release-keys ] || die "unvalidated firmware"
[ -d /data/adb ] && [ ! -L /data/adb ] || die "trusted backup parent missing"
case "$(stat -c '%u:%g:%a' /data/adb)" in
    0:0:700|0:0:750|0:0:755) ;;
    *) die "untrusted backup parent";;
esac
umask 077
lock=/data/local/tmp/degoogle.lockdir
mkdir "$lock" || die "DeGoogle lock is already held"
trap 'rmdir "$lock" 2>/dev/null || true' EXIT
trap 'exit 1' HUP INT TERM
boot="$(cat /proc/sys/kernel/random/boot_id)" || die "missing boot identity"
[ -n "$boot" ] || die "missing boot identity"
# Confirm ordinary stock files are visible; the actual transaction still
# requires separate, full mount and namespace preflight.
for path in /apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk /product/priv-app/Phonesky/Phonesky.apk /system_ext/priv-app/GoogleServicesFramework/GoogleServicesFramework.apk; do
    [ -f "$path" ] && [ ! -L "$path" ] || die "stock file not visible: $path"
done
total=0
for pkg in com.google.android.gms com.android.vending com.google.android.gsf; do
    raw="$(timeout 20 pm path "$pkg")" || die "PM query failed: $pkg"
    paths="$(apex_pkg_paths "$pkg" "$raw")" || die "invalid package path: $pkg"
    for path in $paths; do
        size="$(stat -c %s "$path")" || die "cannot stat $path"
        case "$size" in ''|*[!0-9]*) die "invalid file size";; esac
        total=$((total + size))
    done
done
free="$(df -k /data/adb | awk 'NR==2 {print $4}')" || die "cannot query storage"
case "$free" in ''|*[!0-9]*) die "unknown free storage";; esac
[ "$free" -ge "$(( (total+1023)/1024 + 524288 ))" ] || die "not enough free storage for verified backup and 512 MiB headroom"
dir="$(mktemp -d /data/adb/degoogle-apex-backup.XXXXXX)" || die "cannot create private backup"
[ "$(stat -c '%u:%g:%a' "$dir")" = 0:0:700 ] || die "unsafe backup directory"
printf '%s\n' "$boot" > "$dir/boot"
getprop ro.build.fingerprint > "$dir/fingerprint"
printf 'Backup directory: %s\n' "$dir"
for pkg in com.google.android.gms com.android.vending com.google.android.gsf; do
    printf 'Capturing %s\n' "$pkg"
    apex_pkg_snapshot "$pkg" "$dir" || die "backup incomplete for $pkg; files retained at $dir"
    count="$(wc -l < "$dir/$pkg/apks.tsv")"
    printf 'PASS: %s (%s APK files)\n' "$pkg" "$count"
done
[ "$boot" = "$(cat /proc/sys/kernel/random/boot_id)" ] || die "boot identity changed"
sync || die "cannot sync backup"
printf 'APK_BACKUP_PROBE_COMPLETE\n' > "$dir/complete"
sync || die "cannot sync completion marker"
echo 'PASS: APK backups and package identities captured; no package data or registry changed'
echo 'NOTE: This is not a backup of application data or account credentials.'
