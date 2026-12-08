# Android 17 pre-activation package-state evidence and APK backup.
# The caller owns an exclusive operation lock and a root-private stage.
# No PM writes, force-stop, data removal, mount or package-registry mutation.
# These files are recovery inputs, not a guarantee of restored login sessions.

apex_pkg_paths()
{
    local package="$1" raw="$2" line path seen="" n=0
    case "$package" in com.google.android.gms|com.android.vending|com.google.android.gsf) ;; *) return 1;; esac
    [ -n "$raw" ] || return 1
    while IFS= read -r line; do
        case "$line" in package:/*) path="${line#package:}";; *) return 1;; esac
        case "$path" in *[!a-zA-Z0-9_./~@=+-]*|*/../*|*/./*|*//*|*/..|*/.) return 1;; esac
        case "$package:$path" in
            "com.google.android.gms:/apex/com.google.android.gmssystem/priv-app/"*.apk|            "com.google.android.gms:/product/priv-app/"*.apk|            "com.google.android.vending:/product/priv-app/"*.apk|            "com.google.android.gsf:/system_ext/priv-app/"*.apk|            "$package:/data/app/"*.apk) ;;
            *) return 1;;
        esac
        case " $seen " in *" $path "*) return 1;; esac
        seen="$seen $path"
        n=$((n+1))
    done <<EOF
$raw
EOF
    [ "$n" -gt 0 ] || return 1
    for path in $seen; do printf '%s\n' "$path"; done
}
apex_pkg_hash()
{
    local h
    h="$(sha256sum "$1")" || return 1
    h="${h%% *}"
    [ "${#h}" = 64 ] || return 1
    case "$h" in *[!0-9a-f]*) return 1;; esac
    printf '%s\n' "$h"
}
apex_pkg_copy()
{
    local source="$1" dest="$2" before after copied
    [ -f "$source" ] && [ ! -L "$source" ] && [ ! -e "$dest" ] && [ ! -L "$dest" ] || return 1
    before="$(apex_pkg_hash "$source")" || return 1
    cp "$source" "$dest" || return 1
    chmod 0600 "$dest" || return 1
    copied="$(apex_pkg_hash "$dest")" || return 1
    after="$(apex_pkg_hash "$source")" || return 1
    [ "$before" = "$copied" ] && [ "$before" = "$after" ] || return 1
    printf '%s\n' "$before"
}
apex_pkg_snapshot()
{
    local pkg="$1" dir="$2" before after paths path n=0 digest
    case "$pkg" in com.google.android.gms|com.android.vending|com.google.android.gsf) ;; *) return 1;; esac
    [ -d "$dir" ] && [ ! -L "$dir" ] || return 1
    [ "$(stat -c '%u:%g:%a' "$dir")" = 0:0:700 ] || return 1
    [ ! -e "$dir/$pkg" ] && [ ! -L "$dir/$pkg" ] || return 1
    umask 077
    mkdir "$dir/$pkg" || return 1
    dir="$dir/$pkg"
    before="$(timeout 20 pm path "$pkg")" || return 1
    paths="$(apex_pkg_paths "$pkg" "$before")" || return 1
    timeout 30 dumpsys package "$pkg" > "$dir/package.before" || return 1
    grep -Fq "Package [$pkg]" "$dir/package.before" || return 1
    : > "$dir/apks.tsv" || return 1
    for path in $paths; do
        n=$((n+1))
        digest="$(apex_pkg_copy "$path" "$dir/$n.apk")" || return 1
        printf '%s\t%s\t%s\n' "$n.apk" "$digest" "$path" >> "$dir/apks.tsv" || return 1
    done
    after="$(timeout 20 pm path "$pkg")" || return 1
    [ "$before" = "$after" ] || return 1
    timeout 30 dumpsys package "$pkg" > "$dir/package.after" || return 1
    # Compare stable package identity fields rather than volatile usage counts.
    for f in before after; do
        grep -E '^[[:space:]]*(codePath=|versionCode=|versionName=|userId=|appId=|signatures=|pkgFlags=|privateFlags=|User [0-9]+:)' "$dir/package.$f" > "$dir/identity.$f" || return 1
    done
    cmp -s "$dir/identity.before" "$dir/identity.after" || return 1
    sync || return 1
    printf 'APK_BACKUP_VERIFIED\n' > "$dir/complete" || return 1
    sync
}


# Revalidate an existing device backup immediately before use. Paths come
# from the current PM query, never from the saved manifest. A prior PASS
# does not authorize using stale files or a different package identity.
apex_pkg_verify_copies()
{
    local snapshot="$1" paths="$2" path n=0 digest live expected="" line
    [ -d "$snapshot" ] && [ ! -L "$snapshot" ] || return 1
    [ -f "$snapshot/apks.tsv" ] && [ ! -L "$snapshot/apks.tsv" ] || return 1
    [ -n "$paths" ] || return 1
    while IFS= read -r path; do
        [ -n "$path" ] && [ -f "$path" ] && [ ! -L "$path" ] || return 1
        n=$((n+1))
        [ -f "$snapshot/$n.apk" ] && [ ! -L "$snapshot/$n.apk" ] || return 1
        digest="$(apex_pkg_hash "$snapshot/$n.apk")" || return 1
        live="$(apex_pkg_hash "$path")" || return 1
        [ "$digest" = "$live" ] || return 1
        line="$(printf '%s\t%s\t%s' "$n.apk" "$digest" "$path")"
        if [ -z "$expected" ]; then expected="$line"; else
            expected="$expected
$line"
        fi
    done <<EOF
$paths
EOF
    [ "$n" -gt 0 ] && [ "$(cat "$snapshot/apks.tsv")" = "$expected" ]
}
apex_pkg_verify_snapshot()
(
    local pkg="$1" dir="$2" snapshot raw paths f work
    case "$pkg" in com.google.android.gms|com.android.vending|com.google.android.gsf) ;; *) return 1;; esac
    [ -d "$dir" ] && [ ! -L "$dir" ] || return 1
    [ "$(stat -c '%u:%g:%a' "$dir")" = 0:0:700 ] || return 1
    snapshot="$dir/$pkg"
    [ -d "$snapshot" ] && [ ! -L "$snapshot" ] || return 1
    [ "$(stat -c '%u:%g:%a' "$snapshot")" = 0:0:700 ] || return 1
    for f in complete identity.before identity.after; do
        [ -f "$snapshot/$f" ] && [ ! -L "$snapshot/$f" ] || return 1
    done
    [ "$(cat "$snapshot/complete")" = APK_BACKUP_VERIFIED ] || return 1
    cmp -s "$snapshot/identity.before" "$snapshot/identity.after" || return 1
    raw="$(timeout 20 pm path "$pkg")" || return 1
    paths="$(apex_pkg_paths "$pkg" "$raw")" || return 1
    work="$(mktemp -d "$dir/.verify.XXXXXX")" || return 1
    trap 'rm -f "$work/before" "$work/after" "$work/identity"; rmdir "$work"' EXIT
    timeout 30 dumpsys package "$pkg" > "$work/before" || return 1
    grep -Fq "Package [$pkg]" "$work/before" || return 1
    grep -E '^[[:space:]]*(codePath=|versionCode=|versionName=|userId=|appId=|signatures=|pkgFlags=|privateFlags=|User [0-9]+:)' "$work/before" > "$work/identity" || return 1
    cmp -s "$work/identity" "$snapshot/identity.before" || return 1
    apex_pkg_verify_copies "$snapshot" "$paths" || return 1
    [ "$raw" = "$(timeout 20 pm path "$pkg")" ] || return 1
    timeout 30 dumpsys package "$pkg" > "$work/after" || return 1
    grep -E '^[[:space:]]*(codePath=|versionCode=|versionName=|userId=|appId=|signatures=|pkgFlags=|privateFlags=|User [0-9]+:)' "$work/after" > "$work/identity" || return 1
    cmp -s "$work/identity" "$snapshot/identity.before"
)
