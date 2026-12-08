# Read-only planning for updated APK directory preservation and narrow
# parser-cache inspection. No PackageManager writes or filesystem mutation.
# Current scope: Android 17 owner-user GMS/Play Store on the tested layout.
# The coordinator must revalidate these results after framework quiescence.

apex_code_dir()
{
    local pkg="$1" paths="$2" line dir="" candidate parent leaf base=0 seen=""
    case "$pkg" in com.google.android.gms|com.android.vending) ;; *) return 1;; esac
    [ -n "$paths" ] || return 1
    while IFS= read -r line; do
        candidate="${line%/*}"
        parent="${candidate%/*}"
        leaf="${candidate##*/}"
        [ "$candidate" != "$line" ] && [ "${parent%/*}" = /data/app ] || return 1
        printf '%s\n' "${parent##*/}" | grep -Eq '^~~[A-Za-z0-9_=-]+$' || return 1
        case "$leaf" in "$pkg"-*) ;; *) return 1;; esac
        printf '%s\n' "${leaf#"$pkg"-}" | grep -Eq '^[A-Za-z0-9_=-]+$' || return 1
        case "${line##*/}" in
            base.apk) base=$((base+1));;
            split_*.apk) printf '%s\n' "${line##*/}" | grep -Eq '^split_[A-Za-z0-9_.-]+[.]apk$' || return 1;;
            *) return 1;;
        esac
        case " $seen " in *" $line "*) return 1;; esac
        seen="$seen $line"
        if [ -z "$dir" ]; then dir="$candidate"; else [ "$dir" = "$candidate" ] || return 1; fi
    done <<EOF
$paths
EOF
    [ "$base" = 1 ] && [ -n "$dir" ] || return 1
    printf '%s\n' "$dir"
}

apex_code_validate()
{
    local pkg="$1" paths="$2" vault="$3" policy="$4" dir path actual p1 p2
    dir="$(apex_code_dir "$pkg" "$paths")" || return 1
    [ -d "$dir" ] && [ ! -L "$dir" ] && [ -d "$vault" ] && [ ! -L "$vault" ] || return 1
    [ "$(realpath "$dir")" = "$dir" ] && [ "$(realpath "$vault")" = "$vault" ] || return 1
    case "$vault" in /data/adb|/data/adb/degoogle-code.*) ;; *) return 1;; esac
    [ "$(stat -c '%u:%g:%a' "$vault")" = 0:0:700 ] || return 1
    [ "$(stat -c %d "$dir")" = "$(stat -c %d "$vault")" ] || return 1
    p1="$(apex_data_policy "$policy" "$dir")" || return 1
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] || return 1
    # Compare all APKs in the top-level code directory to the PM list.
    # Reject additional APKs or symlinks. Native libraries/oat stay in place.
    actual="$(find "$dir" -maxdepth 1 -name '*.apk' -print | LC_ALL=C sort)" || return 1
    [ "$actual" = "$(printf '%s\n' "$paths" | LC_ALL=C sort)" ] || return 1
    for path in $paths; do
        [ -f "$path" ] && [ ! -L "$path" ] && [ "$(realpath "$path")" = "$path" ] || return 1
    done
    printf '%s\n' "$dir"
}

# Exact cache filename shape used by PackageCacher on the observed firmware.
# Only factory GMS and Phonesky; GSF handling remains a separate decision.
apex_cache_name()
{
    case "$1" in PrebuiltGmsCoreVic@362204000-*|Phonesky-*) ;; *) return 1;; esac
    printf '%s\n' "$1" | grep -Eq '^(PrebuiltGmsCoreVic@362204000|Phonesky)-[0-9]+--?[0-9]+$'
}
apex_cache_plan()
{
    local root="$1" d f name
    [ -d "$root" ] && [ ! -L "$root" ] || return 1
    [ "$(realpath "$root")" = "$root" ] || return 1
    for d in "$root"/*; do
        [ -e "$d" ] || [ -L "$d" ] || continue
        # Unrecognized entries may be old cache formats; fail closed.
        [ -d "$d" ] && [ ! -L "$d" ] || return 1
        printf '%s\n' "${d##*/}" | grep -Eq '^[a-f0-9]{40}$' || return 1
        for f in "$d"/PrebuiltGmsCoreVic@362204000-* "$d"/Phonesky-*; do
            [ -e "$f" ] || [ -L "$f" ] || continue
            name="${f##*/}"
            apex_cache_name "$name" || return 1
            [ -f "$f" ] && [ ! -L "$f" ] || return 1
            [ "$(realpath "$f")" = "$f" ] || return 1
            printf '%s\n' "$f"
        done
    done
}

# Activation must retain the exact fresh stock parser-cache entry.
apex_stock_cache_fingerprint()
{
    local root="$1" backing="$2" files file mtime apex_mtime digest
    [ -f "$backing" ] && [ ! -L "$backing" ] || return 1
    files="$(apex_cache_plan "$root")" || return 1
    file="$(printf '%s\n' "$files" | grep '/PrebuiltGmsCoreVic@362204000-')" || return 1
    [ "$(printf '%s\n' "$file" | wc -l | tr -d ' ')" = 1 ] || return 1
    [ "$(stat -c '%u:%g:%a' "$file")" = 1000:1000:600 ] || return 1
    mtime="$(stat -c %Y "$file")" || return 1
    apex_mtime="$(stat -c %Y "$backing")" || return 1
    [ "$mtime" -gt "$apex_mtime" ] || return 1
    digest="$(sha256sum "$file")" || return 1
    printf '%s\n%s\n%s\n' "$file" "$mtime" "${digest%% *}"
}
apex_stock_cache_verify()
{
    local expected="$3" actual
    [ -n "$expected" ] || return 1
    actual="$(apex_stock_cache_fingerprint "$1" "$2")" || return 1
    [ "$actual" = "$expected" ]
}
