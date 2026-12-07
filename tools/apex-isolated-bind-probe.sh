#!/system/bin/sh
# Experimental capability probe. Never run in an existing system namespace.
# Bind the stock APK onto itself only inside a disposable slave namespace.
# Does not alter package data, APK bytes, global mounts, or restart services.
set -eu
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail "root required"
if [ "${1:-}" != --isolated ]; then
    [ "$#" = 0 ] || fail "unexpected arguments"
    parent="$(readlink /proc/self/ns/mnt)" || fail "parent namespace unavailable"
    exec unshare -m /system/bin/sh "$0" --isolated "$parent"
fi
[ "$#" = 2 ] || fail "missing parent namespace"
ns="$(readlink /proc/self/ns/mnt)" || fail "namespace unavailable"
initns="$(readlink /proc/1/ns/mnt)" || fail "init namespace unavailable"
[ -n "$ns" ] && [ "$ns" != "$2" ] && [ "$ns" != "$initns" ] || fail "not isolated"
# rslave is sufficient to prevent outbound propagation. Do not rely on
# toybox rprivate: some versions map that option to MS_SLAVE|MS_REC.
mount -o rslave none / || fail "cannot prevent outbound propagation"
# Inspect the actual result before creating any bind mount.
awk '
    { for (i=7;i<=NF && $i!="-";i++) if ($i ~ /^shared:/) bad=1 }
    END { exit (NR==0 || bad) }
' /proc/self/mountinfo || fail "shared mounts remain"
set -- /apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@*/PrebuiltGmsCoreVic.apk
[ "$#" = 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || fail "stock APK ambiguous or absent"
target="$1"
printf 'namespace=%s init=%s target=%s\n' "$ns" "$initns" "$target"
# Refuse preexisting overlays at or above the APK, except stock APEX mounts.
awk -v t="$target" '
    $5 ~ /^\/apex\/com[.]google[.]android[.]gmssystem(@[0-9]+)?\// {
        p=$5; sub(/^\/apex\/com[.]google[.]android[.]gmssystem(@[0-9]+)?/, "", p)
        q=t; sub(/^\/apex\/com[.]google[.]android[.]gmssystem/, "", q)
        if (p==q || index(q,p "/")==1 || index(p,q "/")==1) bad=1
    }
    $5=="/apex/com.google.android.gmssystem" {
        count++; if ($4!="/" || $6 !~ /(^|,)ro(,|$)/) bad=1
    }
    END { exit (count!=1 || bad) }
' /proc/self/mountinfo || fail "stock mount layout not established"
before="$(stat -c '%d:%i:%s' "$target")" || fail "stock identity unavailable"
mounted=0
cleanup() {
    if [ "$mounted" = 1 ]; then
        umount "$target" || printf 'WARNING: isolated unmount failed; namespace exits\n' >&2
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mount -o bind "$target" "$target" || fail "bind refused"
mounted=1
awk -v t="$target" '$5==t {n++} END {exit n!=1}' /proc/self/mountinfo || fail "bind not confirmed"
[ "$(stat -c '%d:%i:%s' "$target")" = "$before" ] || fail "file identity changed"
umount "$target" || fail "unmount refused"
mounted=0
awk -v t="$target" '$5==t {bad=1} END {exit (NR==0 || bad)}' /proc/self/mountinfo || fail "mount remains"
[ "$(stat -c '%d:%i:%s' "$target")" = "$before" ] || fail "stock identity changed"
echo 'PASS: isolated stock APK self-bind and unmount; no replacement or restart performed'
