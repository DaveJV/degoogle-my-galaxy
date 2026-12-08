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

# Compare restored stock code by APK basename and content, not by /data/app
# directory: PackageInstaller chooses a new random directory on reinstall.
# All checks are read-only. Call before authorizing return of preserved data.
apex_stock_update_verify_files()
(
    local snapshot="$1" paths="$2" original name digest extra live count=0
    local base path matched
    apex_stock_update_manifest "$snapshot" >/dev/null || return 1
    apex_code_dir com.google.android.gms "$paths" >/dev/null || return 1
    while IFS="$(printf '\t')" read -r name digest original extra; do
        base="${original##*/}"
        matched=""
        for path in $paths; do
            [ "${path##*/}" = "$base" ] || continue
            [ -z "$matched" ] || return 1
            matched="$path"
        done
        [ -n "$matched" ] && [ -f "$matched" ] && [ ! -L "$matched" ] || return 1
        [ "$(realpath "$matched")" = "$matched" ] || return 1
        live="$(apex_pkg_hash "$matched")" || return 1
        [ "$live" = "$digest" ] || return 1
        count=$((count+1))
    done < "$snapshot/apks.tsv"
    [ "$count" = 12 ] &&
        [ "$(printf '%s\n' "$paths" | wc -l | tr -d ' ')" = "$count" ]
)

# Check the active package block (never the hidden factory block). Actual
# APK hashes provide the signer/content check; UID and flags are additional
# preconditions before the caller stops the framework for data return.
apex_stock_update_identity()
{
    local file="$1" expected_uid="$2" expected_version="$3"
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    awk -v uid="$expected_uid" -v version="$expected_version" '
        /^Hidden system packages:/ { active=0 }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / {
            if (!hidden) {active=1; n++}
        }
        /^Hidden system packages:/ {hidden=1}
        active && /^[[:space:]]*appId=/ {
            sub(/^[[:space:]]*appId=/,"")
            if ($0==uid) id++; else bad=1
        }
        active && /^[[:space:]]*versionCode=/ {
            sub(/^[[:space:]]*versionCode=/,"")
            if ($1==version) v++; else bad=1
        }
        active && /^[[:space:]]*pkgFlags=/ {
            if ($0 ~ /(^|[[:space:]])UPDATED_SYSTEM_APP([[:space:]]|]|$)/) flags++; else bad=1
        }
        active && /^[[:space:]]*sharedUser=/ {bad=1}
        END {exit !(n==1 && id==1 && v==1 && flags==1 && !bad)}
    ' "$file"
}
