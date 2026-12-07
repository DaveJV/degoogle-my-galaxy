#!/system/bin/sh
# Experimental offline staging only. No mount, package changes or restart.
set -eu
STOCK=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk
EXPECTED=1094fa60ace2367ac52bd08d1bd4f33fa8144ba930e355121b28234b8ebbf382
LABEL=u:object_r:system_file:s0
die() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
hash_matches() {
    local result
    result="$(sha256sum "$1")" || return 1
    [ "${result%% *}" = "$2" ]
}
context_of() {
    ls -ldZ "$1" | awk 'NR==1 {print $5}'
}
stock_attributes() {
    [ -f "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -c '%u:%g:%a' "$1")" = 1000:1000:644 ] &&
        [ "$(context_of "$1")" = "$LABEL" ]
}
stage_copy() {
    local src="$1" dst="$2" expected="$3"
    [ -f "$src" ] && [ ! -L "$src" ] && [ ! -e "$dst" ] && [ ! -L "$dst" ] || return 1
    hash_matches "$src" "$expected" || return 1
    cp "$src" "$dst" || return 1
    chown 1000:1000 "$dst" || return 1
    chmod 0644 "$dst" || return 1
    chcon "$LABEL" "$dst" || return 1
    stock_attributes "$dst" && hash_matches "$dst" "$expected"
}
main() {
    [ "$#" = 1 ] || die "usage: apex-stage-probe.sh /absolute/path/to/microG.apk"
    [ "$(id -u)" = 0 ] || die "root required"
    [ "$(getprop ro.build.fingerprint)" = samsung/e3qcsx/e3q:17/CP2A.260605.016/S928WVLU6EZIF:user/release-keys ] || die "untested firmware"
    [ "$(getenforce)" = Enforcing ] || die "SELinux must be enforcing"
    stock_attributes "$STOCK" || die "unexpected stock APK attributes"
    case "$1" in /*) ;; *) die "absolute source path required";; esac
    [ -d /data/adb ] && [ ! -L /data/adb ] || die "trusted staging parent missing"
    case "$(stat -c '%u:%g:%a' /data/adb)" in
        0:0:700|0:0:750|0:0:755) ;;
        *) die "untrusted staging parent attributes";;
    esac
    umask 077
    work="$(mktemp -d /data/adb/degoogle-apex-stage.XXXXXX)" || die "cannot create stage"
    dst="$work/PrebuiltGmsCoreVic.apk"
    # Fresh private directory: cleanup only these paths, no recursive removal.
    trap 'rm -f "$dst"; rmdir "$work"' EXIT
    trap 'exit 1' HUP INT TERM
    [ "$(stat -c '%u:%g:%a' "$work")" = 0:0:700 ] || die "unsafe staging directory"
    stage_copy "$1" "$dst" "$EXPECTED" || die "APK staging or verification failed"
    ls -lZ "$dst"
    sha256sum "$dst"
    echo 'PASS: audited microG payload staged with stock attributes; removing temporary copy'
}
main "$@"
