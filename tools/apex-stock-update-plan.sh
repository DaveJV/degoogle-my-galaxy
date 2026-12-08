# Verify saved GMS update APKs without depending on the current /data/app
# path. After a framework scan the old raw directory must not be returned.
# Output is a list of verified APK paths for the normal package installer.
apex_stock_update_paths()
(
    local dir="$1" snapshot f
    case "$dir" in /data/adb/degoogle-apex-backup.*) ;; *) return 1;; esac
    [ "${dir%/*}" = /data/adb ] && apex_data_private "$dir" || return 1
    snapshot="$dir/com.google.android.gms"
    apex_data_private "$snapshot" || return 1
    [ "$(realpath "$snapshot")" = "$snapshot" ] || return 1
    for f in "$dir/complete" "$dir/fingerprint"; do
        [ -f "$f" ] && [ ! -L "$f" ] || return 1
    done
    [ "$(cat "$dir/complete")" = APK_BACKUP_PROBE_COMPLETE ] || return 1
    [ "$(cat "$dir/fingerprint")" = "$(getprop ro.build.fingerprint)" ] || return 1
    apex_stock_update_manifest "$snapshot"
)

apex_stock_update_manifest()
(
    local snapshot="$1" manifest name digest original extra n=0 paths="" actual f
    for f in complete identity.before identity.after apks.tsv; do
        [ -f "$snapshot/$f" ] && [ ! -L "$snapshot/$f" ] || return 1
    done
    [ "$(cat "$snapshot/complete")" = APK_BACKUP_VERIFIED ] || return 1
    manifest="$snapshot/apks.tsv"
    [ -f "$manifest" ] && [ ! -L "$manifest" ] || return 1
    cmp -s "$snapshot/identity.before" "$snapshot/identity.after" || return 1
    while IFS="$(printf '\t')" read -r name digest original extra; do
        n=$((n+1))
        [ "$name" = "$n.apk" ] && [ -z "$extra" ] || return 1
        [ -f "$snapshot/$name" ] && [ ! -L "$snapshot/$name" ] || return 1
        actual="$(apex_pkg_hash "$snapshot/$name")" || return 1
        [ "$actual" = "$digest" ] || return 1
        paths="$paths$original
"
    done < "$manifest"
    [ "$n" -eq 12 ] || return 1
    apex_code_dir com.google.android.gms "$(printf '%s' "$paths")" >/dev/null || return 1
    n=1
    while [ "$n" -le 12 ]; do
        printf '%s/%s.apk\n' "$snapshot" "$n"
        n=$((n+1))
    done
)
