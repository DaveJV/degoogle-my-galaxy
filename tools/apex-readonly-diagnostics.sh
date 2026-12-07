#!/system/bin/sh
# Read-only collection. No mounts, writes, package changes, or restarts.
section() { printf '\n===== %s =====\n' "$1"; }
if [ "$(id -u)" != 0 ]; then echo 'Root required for complete diagnostics'; exit 1; fi
section firmware
for key in ro.product.model ro.build.version.sdk ro.build.fingerprint ro.control_privapp_permissions init.userspace_reboot.is_supported; do
    printf '%s=' "$key"; getprop "$key"
done
getenforce
section package_paths
for pkg in com.google.android.gms com.google.android.gsf com.android.vending; do
    printf '\n%s\n' "$pkg"; pm path "$pkg"
done
section gms_registration
dumpsys package com.google.android.gms | grep -Ei 'codePath=|systemCodePath=|versionCode=|versionName=|pkgFlags=|privateFlags=|sharedUser|apex|appId=|Hidden system packages'
section mount_namespaces
for role in init servicemanager zygote64 zygote system_server; do
    if [ "$role" = init ]; then pids=1; else pids="$(pidof "$role" 2>/dev/null)"; fi
    for pid in $pids; do
        printf '\n%s PID %s\n' "$role" "$pid"; readlink "/proc/$pid/ns/mnt"
        awk '$5 == "/apex" || $5 ~ /^\/apex\/com[.]google[.]android[.]gmssystem([@\/]|$)/ || $5 == "/product"' "/proc/$pid/mountinfo"
    done
done
section apex_identity
grep 'com.google.android.gmssystem' /apex/apex-info-list.xml
section apk_metadata
for apk in /apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic*/*.apk; do
    [ -f "$apk" ] || continue
    ls -ldZ "$(dirname "$apk")"
    ls -lZ "$apk"
    stat -c '%u:%g %a %Y' "$apk"
    sha256sum "$apk"
done
section apex_permissions
for file in /apex/com.google.android.gmssystem/etc/permissions/*.xml; do
    [ -f "$file" ] || continue
    printf '\n%s\n' "$file"; cat "$file"
done
section staged_sessions
pm get-stagedsessions
section restart_capabilities
if command -v ksud >/dev/null 2>&1; then ksud --help; fi
section package_cache_names
ls -ldZ /data/system/package_cache
find /data/system/package_cache -name '*PrebuiltGmsCoreVic*' -print 2>/dev/null

section effective_privapp_permissions
for pkg in com.google.android.gms com.android.vending; do
    printf '\n%s: allow\n' "$pkg"
    cmd package get-privapp-permissions "$pkg"
    printf '\n%s: deny\n' "$pkg"
    cmd package get-privapp-deny-permissions "$pkg"
done
section product_permission_files
for file in /product/etc/permissions/*.xml /product/etc/sysconfig/*.xml; do
    [ -f "$file" ] || continue
    if grep -q 'com.google.android.gms' "$file"; then
        printf '\n%s\n' "$file"
        sed -n '/<privapp-permissions[^>]*package="com.google.android.gms"/,/<\/privapp-permissions>/p' "$file"
    fi
done
section zygote_services
for key in ro.zygote init.svc.zygote init.svc.zygote_secondary sys.boot_completed; do
    printf '%s=' "$key"; getprop "$key"
done

section permission_definitions
dumpsys package permissions | awk '
    /Permission \[/ { selected = ($0 ~ /android[.]permission[.](ACCESS_ADSERVICES_AD_ID|ACCESS_ADSERVICES_ATTRIBUTION|ACCESS_ADSERVICES_TOPICS|FAKE_PACKAGE_SIGNATURE|INSTALL_LOCATION_PROVIDER|NETWORK_SCAN|WATCH_APPOPS)\]/) }
    selected { print }
'
section restart_identity
cat /proc/sys/kernel/random/boot_id
for role in zygote64 system_server; do
    pid="$(pidof "$role" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*) continue;; esac
    printf '%s PID=%s start=' "$role" "$pid"
    sed 's/^.*) //' "/proc/$pid/stat" | awk '{print $20}'
done
