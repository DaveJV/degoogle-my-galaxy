#!/system/bin/sh
# Generated from tools/apex-worker.parts. Do not edit.

# ---- tools/apex-data-preservation.sh
# Read-only stock application-data preservation preflight.
# No package contents, credentials, or account databases are read or exported.
# APK backups may live in /data/adb; application data must not be copied there.
# The actual snapshot/restore requires a quiescent framework, matching
# encryption policies, verified ownership/labels and a separate restore test.

apex_data_plan_path()
{
    local cls="$1" uid="$2" pkg="$3"
    case "$uid" in 0) ;; *) return 1;; esac
    case "$pkg" in
        com.google.android.gms|com.android.vending|com.google.android.gsf) ;;
        *) return 1;;
    esac
    case "$cls" in
        ce) printf '/data/user/%s/%s\n' "$uid" "$pkg";;
        de) printf '/data/user_de/%s/%s\n' "$uid" "$pkg";;
        *) return 1;;
    esac
}
apex_data_vault_parent()
{
    case "$1:$2" in
        ce:0) printf '/data/misc_ce/0\n';;
        de:0) printf '/data/misc_de/0\n';;
        *) return 1;;
    esac
}
apex_data_policy()
{
    local helper="$1" path="$2" p
    [ -x "$helper" ] && [ -d "$path" ] && [ ! -L "$path" ] || return 1
    p="$("$helper" "$path" 2>/dev/null)" || return 1
    # Only accept the machine-readable complete policy hex format from a verified
    # helper. Never equate missing/empty policy output with a match.
    case "$p" in ''|*[!0-9a-f]*) return 1;; esac
    case "${#p}" in 24|48) ;; *) return 1;; esac
    printf '%s\n' "$p"
}
apex_data_plan()
{
    local cls="$1" pkg="$2" owner="$3" helper="$4" src parent s d meta
    case "$owner" in ''|*[!0-9]*) return 1;; esac
    [ "$owner" -ge 10000 ] && [ "$owner" -lt 100000 ] || return 1
    src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
    parent="$(apex_data_vault_parent "$cls" 0)" || return 1
    [ ! -L "$src" ] || return 1
    if [ ! -e "$src" ]; then
        # Missing CE data is not proof of absence while the user is locked.
        return 1
    fi
    [ -d "$src" ] && [ -d "$parent" ] && [ ! -L "$parent" ] || return 1
    meta="$(stat -c '%u:%g:%a' "$src")" || return 1
    case "$meta" in "$owner:$owner:"*) ;; *) return 1;; esac
    s="$(apex_data_policy "$helper" "$src")" || return 1
    d="$(apex_data_policy "$helper" "$parent")" || return 1
    [ "$s" = "$d" ] || return 1
    # Matching policy bytes alone are not sufficient to authorize a copy. The caller
    # must establish a quiescent framework, and
    # must verify an actual vault directory before writing application data.
    printf '%s %s %s %s\n' "$cls" "$pkg" "$src" "$parent"
}

# ---- tools/apex-data-relocation.sh
# Stock data relocation primitives. NOT an activation entrypoint.
# Caller must hold the DeGoogle lock, verify the stock signer/UID, ensure
# the framework and all package writers are stopped and keep them stopped.
# Never run this on a live application or replace an existing directory.
# Same-filesystem rename keeps inode, encryption and extended attributes.
# A new application's directory must be dealt with by a separate, explicit
# recovery operation before the original can be returned to its path.

apex_data_identity()
{
    [ -d "$1" ] && [ ! -L "$1" ] || return 1
    stat -c '%d:%i:%u:%g:%a' "$1"
}
apex_data_private()
{
    [ -d "$1" ] && [ ! -L "$1" ] &&
        [ "$(stat -c '%u:%g:%a' "$1")" = 0:0:700 ]
}
apex_data_absent()
{
    [ ! -e "$1" ] && [ ! -L "$1" ]
}
# Persist an intent before moving. A failed move or sync leaves evidence
# intact. Recover by inspecting both paths, never just the journal state.
apex_data_record()
{
    local file="$1" state="$2" src="$3" dst="$4" identity="$5" tmp
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    apex_data_private "${file%/*}" || return 1
    [ ! -L "$file" ] || return 1
    tmp="$(mktemp "${file%/*}/.record.XXXXXX")" || return 1
    (umask 077; printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' \
        "$state" "$src" "$dst" "$identity" > "$tmp") || return 1
    sync && mv -f "$tmp" "$file" && sync
}
# Reconcile an interrupted move using exact inode identity and absence of
# the other path. Unknown or conflicting states never authorize mutation.
apex_data_location()
{
    local src="$1" dst="$2" identity="$3"
    [ -n "$identity" ] || return 1
    if [ "$(apex_data_identity "$src")" = "$identity" ] && apex_data_absent "$dst"; then
        printf 'SOURCE\n'
    elif apex_data_absent "$src" && [ "$(apex_data_identity "$dst")" = "$identity" ]; then
        printf 'VAULT\n'
    else
        return 1
    fi
}
apex_data_move()
{
    local cls="$1" pkg="$2" owner="$3" policy="$4" rename="$5" vault="$6" journal="$7"
    local plan src parent dst identity s d
    plan="$(apex_data_plan "$cls" "$pkg" "$owner" "$policy")" || return 1
    src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
    parent="$(apex_data_vault_parent "$cls" 0)" || return 1
    case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
    [ "${vault%/*}" = "$parent" ] || return 1
    apex_data_private "$vault" && apex_data_private "$journal" || return 1
    [ -x "$rename" ] || return 1
    dst="$vault/$pkg"
    apex_data_absent "$dst" && apex_data_absent "$journal/$cls.$pkg" || return 1
    [ "$(stat -c %d "$src")" = "$(stat -c %d "$vault")" ] || return 1
    s="$(apex_data_policy "$policy" "$src")" || return 1
    d="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$s" = "$d" ] || return 1
    identity="$(apex_data_identity "$src")" || return 1
    apex_data_record "$journal/$cls.$pkg" MOVE_INTENT "$src" "$dst" "$identity" || return 1
    [ "$(apex_data_location "$src" "$dst" "$identity")" = SOURCE ] || return 1
    "$rename" "$src" "$dst" || return 1
    [ "$(apex_data_location "$src" "$dst" "$identity")" = VAULT ] || return 1
    [ "$(apex_data_policy "$policy" "$dst")" = "$s" ] || return 1
    apex_data_record "$journal/$cls.$pkg" PRESERVED "$src" "$dst" "$identity"
}


# Return only the exact recorded stock inode. The current stock package
# signer/UID and quiescence must still be established by the coordinator.
# Never remove, rename or overwrite a newly created app data directory.
apex_data_return()
{
    local cls="$1" pkg="$2" policy="$3" rename="$4" vault="$5" journal="$6"
    local src parent dst file state identity loc s d
    src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
    parent="$(apex_data_vault_parent "$cls" 0)" || return 1
    case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
    [ "${vault%/*}" = "$parent" ] || return 1
    apex_data_private "$vault" && apex_data_private "$journal" || return 1
    [ -x "$rename" ] || return 1
    dst="$vault/$pkg"
    file="$journal/$cls.$pkg"
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    state="$(sed -n 's/^state=//p' "$file")" || return 1
    identity="$(sed -n 's/^identity=//p' "$file")" || return 1
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    printf '%s\n' "$identity" | grep -Eq '^[0-9]+:[0-9]+:[0-9]+:[0-9]+:[0-7]+$' || return 1
    [ "$(cat "$file")" = "$(printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' "$state" "$src" "$dst" "$identity")" ] || return 1
    loc="$(apex_data_location "$src" "$dst" "$identity")" || return 1
    d="$(apex_data_policy "$policy" "${src%/*}")" || return 1
    case "$loc" in
        SOURCE)
            # Already returned or never moved.
            [ "$(apex_data_policy "$policy" "$src")" = "$d" ] || return 1
            apex_data_record "$file" RETURNED "$src" "$dst" "$identity"
            ;;
        VAULT)
            [ "$state" != RETURNED ] || return 1
            s="$(apex_data_policy "$policy" "$dst")" || return 1
            [ "$s" = "$d" ] || return 1
            apex_data_record "$file" RETURN_INTENT "$src" "$dst" "$identity" || return 1
            [ "$(apex_data_location "$src" "$dst" "$identity")" = VAULT ] || return 1
            "$rename" "$dst" "$src" || return 1
            [ "$(apex_data_location "$src" "$dst" "$identity")" = SOURCE ] || return 1
            [ "$(apex_data_policy "$policy" "$src")" = "$s" ] || return 1
            apex_data_record "$file" RETURNED "$src" "$dst" "$identity"
            ;;
        *) return 1;;
    esac
}

# ---- tools/apex-data-batch.sh
# Batch orchestration for stock-data relocation. The production backend
# deliberately does not invoke this yet. The caller must supply a verified
# quiescence/stock-identity check, exclusive lock, and trusted native helpers.
# No restart, package database edit, deletion, or mount happens here.
# Experimental scope: GMS only. Play Store and GSF remain unchanged.

apex_batch_preflight()
{
    local policy="$1" rename="$2" ce="$3" de="$4" journal="$5" guard="$6"
    local gms="$7" cls pkg owner vault src parent p_src p_dst
    [ -x "$policy" ] && [ -x "$rename" ] || return 1
    apex_data_private "$journal" || return 1
    "$guard" || return 1
    for cls in ce de; do
        case "$cls" in ce) vault="$ce";; de) vault="$de";; esac
        parent="$(apex_data_vault_parent "$cls" 0)" || return 1
        case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
        [ "${vault%/*}" = "$parent" ] && apex_data_private "$vault" || return 1
        for pkg in com.google.android.gsf com.android.vending; do
            apex_data_absent "$vault/$pkg" && apex_data_absent "$journal/$cls.$pkg" || return 1
        done
        for pkg in com.google.android.gms; do
            owner="$gms"
            apex_data_plan "$cls" "$pkg" "$owner" "$policy" >/dev/null || return 1
            src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
            apex_data_absent "$vault/$pkg" && apex_data_absent "$journal/$cls.$pkg" || return 1
            [ "$(stat -c %d "$src")" = "$(stat -c %d "$vault")" ] || return 1
            p_src="$(apex_data_policy "$policy" "$src")" || return 1
            p_dst="$(apex_data_policy "$policy" "$vault")" || return 1
            [ "$p_src" = "$p_dst" ] || return 1
        done
    done
    "$guard"
}
# Reverse all recorded moves, including incomplete intents. If a conflict
# occurs, retain both directories and attempt other independent returns only
# while the guard still succeeds. Never infer an absent journal is safe if
# its destination exists.
apex_batch_return()
{
    local policy="$1" rename="$2" ce="$3" de="$4" journal="$5" guard="$6"
    local cls pkg vault result=0 file parent
    apex_data_private "$journal" && [ -x "$policy" ] && [ -x "$rename" ] || return 1
    for cls in de ce; do
        case "$cls" in ce) vault="$ce";; de) vault="$de";; esac
        parent="$(apex_data_vault_parent "$cls" 0)" || return 1
        case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
        [ "${vault%/*}" = "$parent" ] && apex_data_private "$vault" || return 1
        for pkg in com.google.android.gsf com.android.vending; do
            apex_data_absent "$vault/$pkg" && apex_data_absent "$journal/$cls.$pkg" || return 1
        done
        for pkg in com.google.android.gms; do
            "$guard" || return 1
            file="$journal/$cls.$pkg"
            if apex_data_absent "$file"; then
                apex_data_absent "$vault/$pkg" || result=1
                continue
            fi
            apex_data_return "$cls" "$pkg" "$policy" "$rename" "$vault" "$journal" || result=1
        done
    done
    [ "$result" = 0 ] && "$guard"
}
# 0 = all preserved; 1 = preflight rejected or failed and returned;
# 2 = incomplete recovery, preserve evidence and do not resume framework.
apex_batch_move()
{
    local policy="$1" rename="$2" ce="$3" de="$4" journal="$5" guard="$6"
    local gms="$7" cls pkg owner vault
    apex_batch_preflight "$@" || return 1
    for cls in ce de; do
        case "$cls" in ce) vault="$ce";; de) vault="$de";; esac
        for pkg in com.google.android.gms; do
            owner="$gms"
            "$guard" || return 2
            if ! apex_data_move "$cls" "$pkg" "$owner" "$policy" "$rename" "$vault" "$journal"; then
                apex_batch_return "$policy" "$rename" "$ce" "$de" "$journal" "$guard" && return 1
                return 2
            fi
        done
    done
    "$guard" || return 2
}

# ---- tools/apex-data-quarantine.sh
# Move a newly created GMS data directory aside before stock return.
# Call only after verifying the active package UID/signature and stopping
# package writers. The original stock inode must still be in its vault.
# Use distinct slots for microG and the temporary stock environment.
apex_data_quarantine()
{
    local cls="$1" slot="$2" owner="$3" policy="$4" rename="$5" vault="$6" journal="$7" guard="$8"
    local pkg=com.google.android.gms src parent stock dst record saved identity state loc p1 p2
    case "$slot" in microg|stock|microg.[1-9]|stock.[1-9]) ;; *) return 1;; esac
    src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
    parent="$(apex_data_vault_parent "$cls" 0)" || return 1
    case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
    [ "${vault%/*}" = "$parent" ] && apex_data_private "$vault" && apex_data_private "$journal" || return 1
    [ -x "$rename" ] && "$guard" || return 1
    stock="$vault/$pkg"
    saved="$journal/$cls.$pkg"
    [ -f "$saved" ] && [ ! -L "$saved" ] || return 1
    identity="$(apex_data_identity "$stock")" || return 1
    [ "$(cat "$saved")" = "$(printf 'schema=1\nstate=PRESERVED\nsource=%s\nvault=%s\nidentity=%s\n' "$src" "$stock" "$identity")" ] || return 1
    p1="$(apex_data_policy "$policy" "$stock")" || return 1
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] || return 1
    dst="$vault/$pkg.$slot"
    record="$journal/$cls.$pkg.$slot"
    if apex_data_absent "$record"; then
        apex_data_absent "$dst" || return 1
        # No replacement data yet: leave the original in the vault.
        if apex_data_absent "$src"; then return 0; fi
        apex_data_plan "$cls" "$pkg" "$owner" "$policy" >/dev/null || return 1
        [ "$(apex_data_policy "$policy" "$src")" = "$p2" ] || return 1
        [ "$(stat -c %d "$src")" = "$(stat -c %d "$vault")" ] || return 1
        identity="$(apex_data_identity "$src")" || return 1
        apex_data_record "$record" MOVE_INTENT "$src" "$dst" "$identity" || return 1
    else
        [ -f "$record" ] && [ ! -L "$record" ] || return 1
        state="$(sed -n 's/^state=//p' "$record")" || return 1
        identity="$(sed -n 's/^identity=//p' "$record")" || return 1
        case "$state" in MOVE_INTENT|PRESERVED) ;; *) return 1;; esac
        [ "$(cat "$record")" = "$(printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' "$state" "$src" "$dst" "$identity")" ] || return 1
        if [ "$state" = PRESERVED ]; then
            # Do not move a later replacement into an already occupied slot.
            [ "$(apex_data_identity "$dst")" = "$identity" ] &&
                apex_data_absent "$src" && [ "$(apex_data_policy "$policy" "$dst")" = "$p2" ]
            return $?
        fi
    fi
    "$guard" || return 1
    loc="$(apex_data_location "$src" "$dst" "$identity")" || return 1
    case "$loc" in
        SOURCE)
            apex_data_plan "$cls" "$pkg" "$owner" "$policy" >/dev/null || return 1
            [ "$(apex_data_policy "$policy" "$src")" = "$p2" ] || return 1
            "$rename" "$src" "$dst" || return 1;;
        VAULT) ;;
        *) return 1;;
    esac
    [ "$(apex_data_location "$src" "$dst" "$identity")" = VAULT ] &&
        [ "$(apex_data_policy "$policy" "$dst")" = "$p2" ] || return 1
    apex_data_record "$record" PRESERVED "$src" "$dst" "$identity"
}

# ---- tools/apex-code-plan.sh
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

# ---- tools/apex-package-state.sh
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

# ---- tools/apex-stock-update-plan.sh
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

# ---- tools/apex-artifact-relocation.sh
# Move only the verified GMS update-code directory.
# Caller holds the operation lock, has stopped all writers, and supplies a
# trusted guard. Return is for pre-scan rollback only: after framework start
# the stock update must be reinstalled through PackageManager. No production entrypoint here.

apex_artifact_identity()
{
    [ ! -L "$1" ] && { [ -f "$1" ] || [ -d "$1" ]; } || return 1
    stat -c '%d:%i:%u:%g:%a:%C' "$1"
}
apex_artifact_location()
{
    local src="$1" dst="$2" identity="$3"
    [ -n "$identity" ] || return 1
    if [ "$(apex_artifact_identity "$src")" = "$identity" ] && apex_data_absent "$dst"; then
        printf 'SOURCE\n'
    elif apex_data_absent "$src" && [ "$(apex_artifact_identity "$dst")" = "$identity" ]; then
        printf 'VAULT\n'
    else
        return 1
    fi
}
apex_artifact_vault()
{
    local vault="$1"
    case "$vault" in /data/adb/degoogle-code.*) ;; *) return 1;; esac
    [ "${vault%/*}" = /data/adb ] && apex_data_private "$vault" &&
        [ "$(realpath "$vault")" = "$vault" ]
}
apex_artifact_key()
{
    local kind="$1" src="$2" pkg="$3"
    case "$kind" in
        code)
            [ "$pkg" = com.google.android.gms ] || return 1
            [ "$(apex_code_dir "$pkg" "$src/base.apk")" = "$src" ] || return 1
            printf 'code.%s\n' "$pkg";;
        *) return 1;;
    esac
}
apex_artifact_write()
{
    local file="$1" state="$2" src="$3" dst="$4" identity="$5" tmp
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    apex_data_private "${file%/*}" && [ ! -L "$file" ] || return 1
    tmp="$(mktemp "${file%/*}/.record.XXXXXX")" || return 1
    (umask 077; printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' \
        "$state" "$src" "$dst" "$identity" > "$tmp") || return 1
    sync && mv -f "$tmp" "$file" && sync
}
apex_artifact_move()
{
    local kind="$1" src="$2" pkg="$3" vault="$4" policy="$5" rename="$6" guard="$7" paths="$8"
    local key dst file identity p1 p2
    apex_artifact_vault "$vault" && [ -x "$policy" ] && [ -x "$rename" ] || return 1
    key="$(apex_artifact_key "$kind" "$src" "$pkg")" || return 1
    apex_artifact_prepare_boot "$vault" && apex_artifact_before_start "$vault" && "$guard" || return 1
    case "$kind" in
        code)
            [ "$(apex_code_validate "$pkg" "$paths" "$vault" "$policy")" = "$src" ] || return 1
            p1="$(apex_data_policy "$policy" "$src")" || return 1;;
    esac
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] && [ "$(stat -c %d "$src")" = "$(stat -c %d "$vault")" ] || return 1
    dst="$vault/$key"; file="$vault/$key.journal"
    apex_data_absent "$dst" && apex_data_absent "$file" || return 1
    identity="$(apex_artifact_identity "$src")" || return 1
    apex_artifact_write "$file" MOVE_INTENT "$src" "$dst" "$identity" || return 1
    apex_artifact_before_start "$vault" && "$guard" && [ "$(apex_artifact_location "$src" "$dst" "$identity")" = SOURCE ] || return 1
    "$rename" "$src" "$dst" || return 1
    [ "$(apex_artifact_location "$src" "$dst" "$identity")" = VAULT ] || return 1
    apex_artifact_write "$file" PRESERVED "$src" "$dst" "$identity"
}
apex_artifact_return_before_scan()
{
    local kind="$1" src="$2" pkg="$3" vault="$4" policy="$5" rename="$6" guard="$7"
    local key dst file identity state loc p1 p2
    apex_artifact_vault "$vault" && [ -x "$policy" ] && [ -x "$rename" ] || return 1
    key="$(apex_artifact_key "$kind" "$src" "$pkg")" || return 1
    dst="$vault/$key"; file="$vault/$key.journal"
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    state="$(sed -n 's/^state=//p' "$file")" || return 1
    identity="$(sed -n 's/^identity=//p' "$file")" || return 1
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    printf '%s\n' "$identity" | grep -Eq '^[0-9]+:[0-9]+:[0-9]+:[0-9]+:[0-7]+:.+$' || return 1
    [ "$(cat "$file")" = "$(printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' "$state" "$src" "$dst" "$identity")" ] || return 1
    apex_artifact_before_start "$vault" && "$guard" || return 1
    [ "$(realpath "${src%/*}")" = "${src%/*}" ] || return 1
    p1="$(apex_data_policy "$policy" "${src%/*}")" || return 1
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] || return 1
    loc="$(apex_artifact_location "$src" "$dst" "$identity")" || return 1
    case "$loc" in
        SOURCE) ;;
        VAULT)
            [ "$state" != RETURNED ] || return 1
            apex_artifact_write "$file" RETURN_INTENT "$src" "$dst" "$identity" || return 1
            apex_artifact_before_start "$vault" && "$guard" && [ "$(apex_artifact_location "$src" "$dst" "$identity")" = VAULT ] || return 1
            "$rename" "$dst" "$src" || return 1
            [ "$(apex_artifact_location "$src" "$dst" "$identity")" = SOURCE ] || return 1;;
        *) return 1;;
    esac
    apex_artifact_write "$file" RETURNED "$src" "$dst" "$identity"
}

# A durable one-way fence is set before any framework start. Any existing
# marker, even an incomplete write, prohibits raw code return.
apex_artifact_boot_id()
{
    cat /proc/sys/kernel/random/boot_id
}
apex_artifact_prepare_boot()
{
    local vault="$1" boot
    apex_artifact_vault "$vault" && apex_data_absent "$vault/framework-started" || return 1
    boot="$(apex_artifact_boot_id)" || return 1
    printf '%s\n' "$boot" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || return 1
    if apex_data_absent "$vault/boot"; then
        # A surviving journal without boot evidence is not a fresh vault.
        apex_data_absent "$vault/code.com.google.android.gms.journal" || return 1
        (umask 077; set -C; printf '%s\n' "$boot" > "$vault/boot") || return 1
        sync || return 1
    fi
    apex_artifact_before_start "$vault"
}
apex_artifact_before_start()
{
    local vault="$1" boot
    apex_artifact_vault "$vault" && apex_data_absent "$vault/framework-started" || return 1
    [ -f "$vault/boot" ] && [ ! -L "$vault/boot" ] || return 1
    boot="$(apex_artifact_boot_id)" || return 1
    [ -n "$boot" ] && [ "$(cat "$vault/boot")" = "$boot" ]
}
apex_artifact_fence_start()
{
    local vault="$1"
    apex_artifact_before_start "$vault" || return 1
    (umask 077; set -C; printf 'STARTED\n' > "$vault/framework-started") || return 1
    sync && [ "$(cat "$vault/framework-started")" = STARTED ]
}

# ---- tools/apex-transaction-journal.sh
# Caller holds the operation lock. APEX_TXN_DIR is a fresh, root-owned 0700
# directory under /data/adb; APEX_TXN_BOOT is the captured kernel boot ID.
# Each target has a separate journal, so failure on the second mount cannot
# overwrite recovery evidence for the first one. Never source these records.
apex_txn_record()
{
    local state="$1" source="$2" target="$3" device="$4" root="$5" stock="$6"
    local dir="${APEX_TXN_DIR:-}" boot="${APEX_TXN_BOOT:-}" key file tmp old
    [ -n "$dir" ] && [ -d "$dir" ] && [ ! -L "$dir" ] || return 1
    [ "$(stat -c '%u:%g:%a' "$dir")" = 0:0:700 ] || return 1
    [ "$boot" = "$(cat /proc/sys/kernel/random/boot_id)" ] && [ -n "$boot" ] || return 1
    case "$state" in INTENT|SEALED|UNMOUNT_INTENT|RESTORED) ;; *) return 1;; esac
    case "$target" in
        /apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk) key=gms ;;
        /apex/com.google.android.gmssystem/etc/permissions/privapp_allowlist_com.google.android.gmssystem.xml) key=permissions ;;
        *) return 1 ;;
    esac
    case "$source" in "$dir/GmsCore.apk"|"$dir/permissions.xml") ;; *) return 1;; esac
    case "$key:$source" in "gms:$dir/GmsCore.apk"|"permissions:$dir/permissions.xml") ;; *) return 1;; esac
    case "$root" in "/adb/${dir##*/}/${source##*/}") ;; *) return 1;; esac
    printf '%s\n' "$device" | grep -Eq '^[0-9]+:[0-9]+$' || return 1
    printf '%s\n' "$stock" | grep -Eq '^[0-9]+:[0-9]+:[0-9]+$' || return 1
    file="$dir/$key.journal"
    [ ! -L "$file" ] || return 1
    if [ -e "$file" ]; then
        [ -f "$file" ] || return 1
        old="$(sed -n 's/^state=//p' "$file")" || return 1
        # The original identity and payload cannot change during a retry.
        [ "$(sed -n 's/^boot=//p' "$file")" = "$boot" ] &&
        [ "$(sed -n 's/^source=//p' "$file")" = "$source" ] &&
        [ "$(sed -n 's/^target=//p' "$file")" = "$target" ] &&
        [ "$(sed -n 's/^device=//p' "$file")" = "$device" ] &&
        [ "$(sed -n 's/^root=//p' "$file")" = "$root" ] &&
        [ "$(sed -n 's/^stock=//p' "$file")" = "$stock" ] || return 1
        case "$old:$state" in
            INTENT:SEALED|INTENT:UNMOUNT_INTENT|INTENT:RESTORED|SEALED:UNMOUNT_INTENT|SEALED:RESTORED|UNMOUNT_INTENT:UNMOUNT_INTENT|UNMOUNT_INTENT:RESTORED|RESTORED:RESTORED) ;;
            *) return 1 ;;
        esac
    else
        [ "$state" = INTENT ] || return 1
    fi
    tmp="$(mktemp "$dir/.journal.XXXXXX")" || return 1
    if ! (umask 077; printf 'schema=1\nboot=%s\nstate=%s\nsource=%s\ntarget=%s\ndevice=%s\nroot=%s\nstock=%s\n' "$boot" "$state" "$source" "$target" "$device" "$root" "$stock" > "$tmp"); then
        rm -f "$tmp"; return 1
    fi
    # Sync before and after atomic replacement. On failure leave all
    # sources and the prior record in place for manual investigation.
    if ! sync || ! mv -f "$tmp" "$file" || ! sync; then
        return 1
    fi
    [ "$(sed -n 's/^state=//p' "$file")" = "$state" ]
}

# ---- tools/apex-transaction-primitives.sh
# APEX transaction primitives. Caller must establish an isolated or authorized
# namespace, lock, stable boot, trusted stage and durable write-ahead journal.
# No entry point until cross-namespace and package-state recovery is validated.
# Never delete sources or use lazy unmount here.

apex_txn_row()
{
    local target="$1"
    awk -v t="$target" '
        $5==t {
            n++; if(NF<10 || $1 !~ /^[0-9]+$/ || $3 !~ /^[0-9]+:[0-9]+$/) bad=1
            for(i=7;i<=NF && $i!="-";i++) if($i~/^shared:/) bad=1
            if(i>NF || NF!=i+3) bad=1
            row=$1 " " $3 " " $4 " " $6
        }
        index($5,t "/")==1 {bad=1}
        END {
            if(NR==0 || n>1 || bad) exit 1
            if(n==1) print row
        }' "${APEX_TXN_MOUNTINFO:-/proc/self/mountinfo}"
}

apex_txn_id()
{
    stat -c '%d:%i:%s' "$1"
}

apex_txn_owned()
{
    local target="$1" source="$2" device="$3" root="$4" row source_id target_id
    [ -f "$source" ] && [ ! -L "$source" ] && [ -f "$target" ] && [ ! -L "$target" ] || return 1
    row="$(apex_txn_row "$target")" || return 1
    [ -n "$row" ] || return 1
    # The row has exactly four whitespace-separated fields from mountinfo.
    # Compare the recorded root and device, not just a matching basename.
    set -- $row
    [ "$#" = 4 ] && [ "$2" = "$device" ] && [ "$3" = "$root" ] || return 1
    source_id="$(apex_txn_id "$source")" || return 1
    target_id="$(apex_txn_id "$target")" || return 1
    [ -n "$source_id" ] && [ "$source_id" = "$target_id" ] || return 1
    printf '%s\n' "$row"
}

apex_txn_seal()
{
    local source="$1" target="$2" device="$3" root="$4" helper="$5" row before opts after
    row="$(apex_txn_owned "$target" "$source" "$device" "$root")" || return 1
    before="${row% *}"; opts="${row##* }"
    case "$opts" in
        ro,nosuid,nodev,noatime|ro,nosuid,nodev,noexec,noatime) return 0 ;;
        rw,nosuid,nodev,noatime) "$helper" "$target" || return 1 ;;
        rw,nosuid,nodev,noexec,noatime) "$helper" "$target" noexec || return 1 ;;
        *) return 1 ;;
    esac
    after="$(apex_txn_owned "$target" "$source" "$device" "$root")" || return 1
    [ "$after" = "$before ro,${opts#rw,}" ]
}

# Mount ownership is recorded as intent BEFORE invoking mount. The callback
# must atomically persist and sync all arguments, including the source root.
# A crash between bind and commit is therefore recoverable by inspection.
apex_txn_bind()
{
    local source="$1" target="$2" device="$3" root="$4" helper="$5" row stock
    [ -f "$source" ] && [ ! -L "$source" ] && [ -f "$target" ] && [ ! -L "$target" ] || return 1
    row="$(apex_txn_row "$target")" || return 1
    [ -z "$row" ] || return 1
    stock="$(apex_txn_id "$target")" || return 1
    [ -n "$stock" ] || return 1
    apex_txn_record INTENT "$source" "$target" "$device" "$root" "$stock" || return 1
    mount -o bind "$source" "$target" || return 1
    apex_txn_seal "$source" "$target" "$device" "$root" "$helper" || return 1
    apex_txn_record SEALED "$source" "$target" "$device" "$root" "$stock"
}

# Re-inspect ownership before unmounting. An intent with no mount may be
# recovered only if the original stock identity is still visible.
apex_txn_undo()
{
    local source="$1" target="$2" device="$3" root="$4" stock="$5" row observed
    row="$(apex_txn_row "$target")" || return 1
    if [ -n "$row" ]; then
        observed="$(apex_txn_owned "$target" "$source" "$device" "$root")" || return 1
        [ "$observed" = "$row" ] || return 1
        apex_txn_record UNMOUNT_INTENT "$source" "$target" "$device" "$root" "$stock" || return 1
        # Re-read after journaling to detect changes; exclusive namespace
        # ownership is still required because shell cannot make this atomic.
        [ "$(apex_txn_owned "$target" "$source" "$device" "$root")" = "$row" ] || return 1
        umount "$target" || return 1
    fi
    row="$(apex_txn_row "$target")" || return 1
    [ -z "$row" ] && [ "$(apex_txn_id "$target")" = "$stock" ] || return 1
    apex_txn_record RESTORED "$source" "$target" "$device" "$root" "$stock"
}

# ---- tools/apex-namespace-recovery.sh
# Read-only inventory of live task mount namespaces. A single scan cannot
# prove absence of pinned namespaces; never authorize payload deletion.
apex_ns_snapshot()
{
    local out="$1" task ns before after pid tid statline count=0 incomplete=0
    [ -d "$out" ] && [ ! -L "$out" ] || return 1
    [ "$(stat -c '%u:%g:%a' "$out")" = 0:0:700 ] || return 1
    [ ! -e "$out/index" ] || return 1
    cat /proc/sys/kernel/random/boot_id > "$out/boot" || return 1
    : > "$out/index" || return 1
    for task in /proc/[0-9]*/task/[0-9]*; do
        [ -d "$task" ] || continue
        tid="${task##*/}"; pid="${task%/task/*}"; pid="${pid##*/}"
        before="$(apex_ns_task_identity "$task")" || {
            [ ! -d "$task" ] || incomplete=1
            continue
        }
        ns="${before%% *}"
        case "$ns" in mnt:\[[0-9]*\]) ;; *) incomplete=1; continue;; esac
        if grep -Fq "$ns " "$out/index"; then
            continue
        fi
        if ! cat "$task/mountinfo" > "$out/mountinfo.$tid"; then
            rm -f "$out/mountinfo.$tid"
            [ ! -d "$task" ] || incomplete=1
            continue
        fi
        after="$(apex_ns_task_identity "$task")" || after=
        if [ "$before" != "$after" ] || [ ! -s "$out/mountinfo.$tid" ]; then
            rm -f "$out/mountinfo.$tid"
            [ ! -d "$task" ] || incomplete=1
            continue
        fi
        printf '%s %s %s %s\n' "$before" "$pid" "$tid" >> "$out/index" || return 1
        count=$((count+1))
    done
    [ "$(cat "$out/boot")" = "$(cat /proc/sys/kernel/random/boot_id)" ] || return 1
    [ "$count" -gt 0 ] && [ "$incomplete" = 0 ]
}
apex_ns_task_identity()
{
    local task="$1" ns1 ns2 line rest start
    ns1="$(readlink "$task/ns/mnt" 2>/dev/null)" || return 1
    line="$(cat "$task/stat" 2>/dev/null)" || return 1
    # comm can contain spaces and parentheses. Strip through its final ') '.
    rest="${line##*) }"
    [ "$rest" != "$line" ] || return 1
    start="$(printf '%s\n' "$rest" | awk '{print $20}')" || return 1
    case "$start" in ''|*[!0-9]*) return 1;; esac
    ns2="$(readlink "$task/ns/mnt" 2>/dev/null)" || return 1
    [ "$ns1" = "$ns2" ] || return 1
    printf '%s %s\n' "$ns1" "$start"
}
# Unmount only inside the namespace already entered by an authorized caller.
# Aggregate journal state belongs to the coordinator, not individual tasks.
apex_ns_undo_one()
{
    local source="$1" target="$2" device="$3" root="$4" stock="$5" row owned now
    row="$(apex_txn_row "$target")" || return 1
    if [ -n "$row" ]; then
        owned="$(apex_txn_owned "$target" "$source" "$device" "$root")" || return 1
        [ "$row" = "$owned" ] || return 1
        umount "$target" || return 1
    fi
    now="$(apex_txn_row "$target")" || return 1
    [ -z "$now" ] || return 1
    now="$(apex_txn_id "$target")" || return 1
    [ "$now" = "$stock" ]
}

# True for an existing task that is not a zombie (Z) or dead (X/x).
apex_ns_task_live()
{
    local line rest state
    [ -d "$1" ] || return 1
    # Failure to read a still-existing task is not proof of exit.
    line="$(cat "$1/stat" 2>/dev/null)" || { [ -d "$1" ]; return $?; }
    rest="${line##*) }"
    [ "$rest" != "$line" ] || return 0
    state="${rest%% *}"
    case "$state" in Z|X|x) return 1;; *) return 0;; esac
}

# Every reachable mount namespace once, as "<mnt:[id]> <nsenter path>":
# task namespaces (all threads) and namespaces pinned only by an open
# descriptor in any thread's descriptor table. A task that still exists but
# cannot be read fails the inventory. An nsfs mount pinning a namespace that
# no task or descriptor reaches cannot be entered safely, so it fails too.
apex_ns_inventory()
{
    local proc="${APEX_PROC:-/proc}" p t fd ns seen=" " out="" pinned root
    for p in "$proc"/[0-9]*; do
        [ -d "$p" ] || continue
        for t in "$p"/task/[0-9]*; do
            if ! ns="$(readlink "$t/ns/mnt" 2>/dev/null)"; then
                # Gone, or a zombie whose namespaces were already released.
                apex_ns_task_live "$t" || continue
                return 1
            fi
            case "$ns" in mnt:\[[0-9]*\]) ;; *) return 1;; esac
            case "$seen" in *" $ns "*) ;; *)
                seen="$seen$ns "
                out="$out$ns $t/ns/mnt
";;
            esac
        done
        for t in "$p"/task/[0-9]*; do
            # A live thread whose descriptor table cannot be listed could hide
            # a pinned namespace.
            if ! ls "$t/fd" >/dev/null 2>&1 && apex_ns_task_live "$t"; then return 1; fi
        done
        for fd in "$p"/fd/* "$p"/task/[0-9]*/fd/*; do
            if ! ns="$(readlink "$fd" 2>/dev/null)"; then
                # A vanished descriptor is fine; a present but unreadable
                # descriptor might pin a mount namespace.
                if [ -L "$fd" ] || [ -e "$fd" ]; then return 1; fi
                continue
            fi
            case "$ns" in mnt:\[[0-9]*\]) ;; *) continue;; esac
            case "$seen" in *" $ns "*) continue;; esac
            seen="$seen$ns "
            out="$out$ns $fd
"
        done
    done
    [ -n "$out" ] || return 1
    # nsfs bind mounts: root field is the pinned namespace, fstype is nsfs.
    pinned="$(for p in "$proc"/[0-9]*; do cat "$p/mountinfo" 2>/dev/null; done |
        awk '{for(i=7;i<=NF && $i!="-";i++); if ($(i+1)=="nsfs") print $4}' | sort -u)"
    for root in $pinned; do
        case "$root" in mnt:\[[0-9]*\]) ;; *) continue;; esac
        case "$seen" in *" $root "*) ;; *) return 1;; esac
    done
    printf '%s' "$out"
}

# ---- tools/apex-coordinator.sh
# GMS-only transaction coordinator. Platform callbacks must be implemented by
# the root worker, not by app-supplied command strings. Keep production gated
# until the worker, namespace recovery and actual PM behavior are validated.
#
# All context paths are created/validated by the root worker before use:
# APEX_COORD_DIR, APEX_CODE_VAULT, APEX_CE_VAULT, APEX_DE_VAULT,
# APEX_POLICY, APEX_RENAME, APEX_CODE, APEX_PATHS, APEX_BACKUP, APEX_UID.
# Platform callbacks: preflight, quiesce, guard, bind, unbind, cache,
# start, verify_microg, verify_factory, reinstall, verify_stock,
# verify_return. These must return nonzero when their postcondition is not met.

apex_coord_state()
{
    local dir="$APEX_COORD_DIR"
    apex_data_private "$dir" || return 1
    if apex_data_absent "$dir/phase"; then
        printf 'NEW\n'
        return 0
    fi
    [ -f "$dir/phase" ] && [ ! -L "$dir/phase" ] || return 1
    cat "$dir/phase"
}

apex_coord_transition()
{
    local old="$1" next="$2" dir="$APEX_COORD_DIR" tmp
    [ "$(apex_coord_state)" = "$old" ] || return 1
    case "$old:$next" in
        NEW:PREPARED|PREPARED:QUIESCING|QUIESCING:QUIESCED|\
        QUIESCED:PRESERVING|PRESERVING:PRESERVED|PRESERVED:BINDING|\
        BINDING:BOUND|BOUND:STARTING|STARTING:ACTIVE|\
        QUIESCING:ABORTING|QUIESCED:ABORTING|PRESERVING:ABORTING|\
        PRESERVED:ABORTING|BINDING:ABORTING|BOUND:ABORTING|\
        ABORTING:ABORTED|STARTING:RESTORE_QUIESCING|ACTIVE:RESTORE_QUIESCING|\
        RESTORE_QUIESCING:RESTORE_UNBINDING|RESTORE_UNBINDING:RESTORE_FACTORY_START|\
        RESTORE_FACTORY_START:RESTORE_INSTALLING|RESTORE_INSTALLING:RESTORE_STOCK_VERIFIED|\
        RESTORE_STOCK_VERIFIED:RESTORE_DATA_QUIESCING|RESTORE_DATA_QUIESCING:RESTORE_DATA_RETURNING|\
        RESTORE_DATA_RETURNING:RESTORE_FINAL_START|RESTORE_FINAL_START:RESTORED|\
        ABORTING:ABORT_STARTING|ABORT_STARTING:ABORTED|\
        PREPARED:ABORTED|REBOOTED:ABORTED|REBOOTED:RESTORE_QUIESCING|\
        REBOOTED:RESTORE_FACTORY_START|REBOOTED:RESTORE_DATA_QUIESCING|\
        REBOOTED:RESTORE_FINAL_START) ;;
        NEW:REBOOTED|ABORTED:REBOOTED|RESTORED:REBOOTED|REBOOTED:REBOOTED) return 1;;
        *:REBOOTED) ;;
        *) return 1;;
    esac
    tmp="$(mktemp "$dir/.phase.XXXXXX")" || return 1
    (umask 077; printf '%s\n' "$next" > "$tmp") || return 1
    sync && mv -f "$tmp" "$dir/phase" && sync
}

apex_coord_return_code()
{
    local file="$APEX_CODE_VAULT/code.com.google.android.gms.journal"
    if apex_data_absent "$file"; then
        apex_data_absent "$APEX_CODE_VAULT/code.com.google.android.gms"
    else
        apex_artifact_return_before_scan code "$APEX_CODE" com.google.android.gms \
            "$APEX_CODE_VAULT" "$APEX_POLICY" "$APEX_RENAME" apex_platform_guard
    fi
}

apex_coord_return_data()
{
    apex_batch_return "$APEX_POLICY" "$APEX_RENAME" "$APEX_CE_VAULT" \
        "$APEX_DE_VAULT" "$APEX_COORD_DIR" apex_platform_guard
}

# Raw returns are valid only before any possible package scan. ABORT_STARTING
# is journaled before the fence, so an interruption after the fence resumes
# with start and verification only, never with another raw return.
apex_coord_abort()
{
    local phase
    phase="$(apex_coord_state)" || return 2
    case "$phase" in
        ABORT_STARTING) apex_coord_abort_finish; return $?;;
        ABORTING) ;;
        *) apex_coord_transition "$phase" ABORTING || return 2;;
    esac
    apex_platform_quiesce && apex_platform_guard || return 2
    apex_artifact_before_start "$APEX_CODE_VAULT" || return 2
    apex_platform_unbind || return 2
    apex_coord_return_data || return 2
    apex_coord_return_code || return 2
    apex_platform_cache || return 2
    apex_coord_transition ABORTING ABORT_STARTING || return 2
    apex_coord_abort_finish
}

apex_coord_abort_finish()
{
    if apex_artifact_before_start "$APEX_CODE_VAULT"; then
        apex_artifact_fence_start "$APEX_CODE_VAULT" || return 2
    fi
    apex_platform_start_stock && apex_platform_verify_stock && apex_platform_verify_return || return 2
    apex_coord_transition ABORT_STARTING ABORTED || return 2
    return 1
}

apex_coord_activate()
{
    [ "$(apex_coord_state)" = NEW ] || return 2
    apex_coord_set_epoch || return 2
    apex_platform_preflight || return 1
    apex_artifact_prepare_boot "$APEX_CODE_VAULT" || return 1
    apex_coord_transition NEW PREPARED || return 2
    apex_coord_transition PREPARED QUIESCING || return 2
    if ! apex_platform_quiesce || ! apex_platform_guard; then apex_coord_abort; return $?; fi
    apex_coord_transition QUIESCING QUIESCED || return 2
    apex_coord_transition QUIESCED PRESERVING || return 2
    if ! apex_artifact_move code "$APEX_CODE" com.google.android.gms \
            "$APEX_CODE_VAULT" "$APEX_POLICY" "$APEX_RENAME" apex_platform_guard "$APEX_PATHS" ||
       ! apex_batch_move "$APEX_POLICY" "$APEX_RENAME" "$APEX_CE_VAULT" \
            "$APEX_DE_VAULT" "$APEX_COORD_DIR" apex_platform_guard "$APEX_UID"; then
        apex_coord_abort; return $?
    fi
    apex_coord_transition PRESERVING PRESERVED || return 2
    apex_coord_transition PRESERVED BINDING || return 2
    if ! apex_platform_bind || ! apex_platform_cache || ! apex_platform_guard; then
        apex_coord_abort; return $?
    fi
    apex_coord_transition BINDING BOUND || return 2
    # Intent precedes the fence; ambiguous start is never treated as pre-scan.
    apex_coord_transition BOUND STARTING || return 2
    apex_artifact_fence_start "$APEX_CODE_VAULT" || return 2
    if apex_platform_start && apex_platform_verify_microg && apex_platform_cache; then
        apex_coord_transition STARTING ACTIVE || return 2
        return 0
    fi
    apex_coord_restore && return 1
    return 2
}

# Settle interrupted data intents by locating the original inode alone. A
# rename either happened or not. After a reboot Android may have recreated a
# replacement at the live path; that replacement is quarantined later and
# never decides where the original is.
apex_coord_settle()
{
    local cls vault file state src dst identity loc
    for cls in ce de; do
        case "$cls" in ce) vault="$APEX_CE_VAULT";; de) vault="$APEX_DE_VAULT";; esac
        file="$APEX_COORD_DIR/$cls.com.google.android.gms"
        apex_data_absent "$file" && continue
        [ -f "$file" ] && [ ! -L "$file" ] || return 1
        state="$(sed -n 's/^state=//p' "$file")"
        case "$state" in MOVE_INTENT|RETURN_INTENT) ;; PRESERVED|RETURNED) continue;; *) return 1;; esac
        src="$(apex_data_plan_path "$cls" 0 com.google.android.gms)" || return 1
        dst="$vault/com.google.android.gms"
        identity="$(sed -n 's/^identity=//p' "$file")"
        [ "$(cat "$file")" = "$(printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' "$state" "$src" "$dst" "$identity")" ] || return 1
        [ -n "$identity" ] || return 1
        if [ "$(apex_data_identity "$dst" 2>/dev/null)" = "$identity" ]; then
            apex_data_record "$file" PRESERVED "$src" "$dst" "$identity" || return 1
        elif [ "$(apex_data_identity "$src" 2>/dev/null)" = "$identity" ] && apex_data_absent "$dst"; then
            apex_data_record "$file" RETURNED "$src" "$dst" "$identity" || return 1
        else
            return 1
        fi
    done
}

# A quarantine rename interrupted before PRESERVED was recorded is settled
# by the replacement inode alone: if the slot holds it, the move happened,
# whatever Android recreated at the live path afterwards.
apex_coord_settle_slot()
{
    local rec="$1" src="$2" dst="$3" identity
    apex_data_absent "$rec" && return 0
    [ -f "$rec" ] && [ ! -L "$rec" ] || return 1
    [ "$(sed -n 's/^state=//p' "$rec")" = MOVE_INTENT ] || return 0
    identity="$(sed -n 's/^identity=//p' "$rec")"
    [ -n "$identity" ] || return 1
    [ "$(cat "$rec")" = "$(printf 'schema=1\nstate=MOVE_INTENT\nsource=%s\nvault=%s\nidentity=%s\n' "$src" "$dst" "$identity")" ] || return 1
    if [ "$(apex_data_identity "$dst" 2>/dev/null)" = "$identity" ]; then
        apex_data_record "$rec" PRESERVED "$src" "$dst" "$identity"
    fi
}

# Quarantine one class. A slot already holding an earlier replacement is
# never reused: a later replacement (recreated after a reboot) goes to the
# next free numbered slot.
apex_coord_quarantine_class()
{
    local cls="$1" slot="$2" vault="$3" s="$2" i=0 rec src
    src="$(apex_data_plan_path "$cls" 0 com.google.android.gms)" || return 1
    while :; do
        rec="$APEX_COORD_DIR/$cls.com.google.android.gms.$s"
        apex_coord_settle_slot "$rec" "$src" "$vault/com.google.android.gms.$s" || return 1
        if [ -f "$rec" ] && [ "$(sed -n 's/^state=//p' "$rec")" = PRESERVED ] && ! apex_data_absent "$src"; then
            i=$((i+1)); [ "$i" -le 9 ] || return 1
            s="$slot.$i"; continue
        fi
        apex_data_quarantine "$cls" "$s" "$APEX_UID" "$APEX_POLICY" "$APEX_RENAME" \
            "$vault" "$APEX_COORD_DIR" apex_platform_guard
        return $?
    done
}

# Classes never moved, or already returned, are skipped: their live
# directory is the original stock inode and must not be quarantined.
apex_coord_quarantine()
{
    local slot="$1" cls vault file
    apex_coord_settle || return 1
    for cls in ce de; do
        case "$cls" in ce) vault="$APEX_CE_VAULT";; de) vault="$APEX_DE_VAULT";; esac
        file="$APEX_COORD_DIR/$cls.com.google.android.gms"
        if apex_data_absent "$file"; then
            apex_data_absent "$vault/com.google.android.gms" || return 1
            continue
        fi
        [ "$(sed -n 's/^state=//p' "$file")" != RETURNED ] || continue
        apex_coord_quarantine_class "$cls" "$slot" "$vault" || return 1
    done
}

# Once start has been attempted (or the boot changed), the only supported
# code recovery is stock factory scan followed by normal PackageInstaller
# restoration. Never invoke raw update-code return on this branch. Every
# step is idempotent, so a retry resumes at the journaled phase.
apex_coord_restore()
{
    local phase next
    phase="$(apex_coord_state)" || return 2
    case "$phase" in
        STARTING|ACTIVE)
            apex_coord_transition "$phase" RESTORE_QUIESCING || return 2
            phase=RESTORE_QUIESCING;;
        REBOOTED)
            phase="$(apex_coord_reboot_resume)" || return 2
            [ "$phase" != ABORTED ] || return 0;;
        RESTORE_QUIESCING|RESTORE_UNBINDING|RESTORE_FACTORY_START|RESTORE_INSTALLING|\
        RESTORE_STOCK_VERIFIED|RESTORE_DATA_QUIESCING|RESTORE_DATA_RETURNING|RESTORE_FINAL_START) ;;
        RESTORED|ABORTED) return 0;;
        *) return 2;;
    esac
    while :; do
        case "$phase" in
            RESTORE_QUIESCING)
                apex_platform_quiesce && apex_platform_guard || return 2
                next=RESTORE_UNBINDING;;
            RESTORE_UNBINDING)
                apex_platform_quiesce && apex_platform_guard || return 2
                apex_platform_unbind && apex_platform_cache && apex_coord_quarantine microg || return 2
                next=RESTORE_FACTORY_START;;
            RESTORE_FACTORY_START)
                apex_platform_start_stock && apex_platform_verify_factory || return 2
                next=RESTORE_INSTALLING;;
            RESTORE_INSTALLING)
                apex_platform_reinstall && apex_platform_verify_stock || return 2
                next=RESTORE_STOCK_VERIFIED;;
            RESTORE_STOCK_VERIFIED) next=RESTORE_DATA_QUIESCING;;
            RESTORE_DATA_QUIESCING)
                apex_platform_quiesce && apex_platform_guard || return 2
                next=RESTORE_DATA_RETURNING;;
            RESTORE_DATA_RETURNING)
                apex_platform_quiesce && apex_platform_guard || return 2
                apex_coord_quarantine stock && apex_coord_return_data || return 2
                next=RESTORE_FINAL_START;;
            RESTORE_FINAL_START)
                apex_platform_start_stock && apex_platform_verify_stock && apex_platform_verify_return || return 2
                next=RESTORED;;
            *) return 2;;
        esac
        apex_coord_transition "$phase" "$next" || return 2
        phase="$next"
        [ "$phase" != RESTORED ] || return 0
    done
}

# ------------------------------------------------------------ reboot handling

apex_coord_set_epoch()
{
    local dir="$APEX_COORD_DIR" boot tmp
    boot="$(apex_artifact_boot_id)" || return 1
    printf '%s\n' "$boot" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || return 1
    tmp="$(mktemp "$dir/.epoch.XXXXXX")" || return 1
    (umask 077; printf '%s\n' "$boot" > "$tmp") || return 1
    sync && mv -f "$tmp" "$dir/epoch" && sync
}

apex_coord_boot_changed()
{
    local f="$APEX_COORD_DIR/epoch"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    [ "$(cat "$f")" != "$(apex_artifact_boot_id)" ]
}

# True if the code directory or any data class is (or may be) in a vault.
apex_coord_moved()
{
    local file loc cls
    file="$APEX_CODE_VAULT/code.com.google.android.gms.journal"
    if ! apex_data_absent "$file" || ! apex_data_absent "$APEX_CODE_VAULT/code.com.google.android.gms"; then
        loc="$(apex_artifact_location "$APEX_CODE" "$APEX_CODE_VAULT/code.com.google.android.gms" \
            "$(sed -n 's/^identity=//p' "$file" 2>/dev/null)")" || return 0
        [ "$loc" = SOURCE ] || return 0
    fi
    apex_coord_settle || return 0
    for cls in ce de; do
        file="$APEX_COORD_DIR/$cls.com.google.android.gms"
        apex_data_absent "$file" && continue
        [ "$(sed -n 's/^state=//p' "$file")" = RETURNED ] || return 0
    done
    return 1
}

# A full reboot cleared every bind and any temporary state; temporary root
# may have been regained only now. Record the new epoch and the phase that
# was interrupted. Never resumes activation.
apex_coord_reconcile_boot()
{
    local phase dir="$APEX_COORD_DIR"
    phase="$(apex_coord_state)" || return 1
    case "$phase" in NEW|ABORTED|RESTORED) apex_coord_set_epoch; return $?;; REBOOTED) ;; *)
        (umask 077; printf '%s\n' "$phase" > "$dir/rebooted-from") && sync || return 1
        apex_coord_transition "$phase" REBOOTED || return 1;;
    esac
    apex_coord_set_epoch
}

apex_coord_reboot_resume()
{
    local from next
    from="$(cat "$APEX_COORD_DIR/rebooted-from")" || return 1
    case "$from" in
        PREPARED|QUIESCING|QUIESCED|PRESERVING|PRESERVED|BINDING|BOUND|ABORTING|ABORT_STARTING)
            if ! apex_coord_moved; then
                apex_platform_verify_stock || return 1
                apex_coord_transition REBOOTED ABORTED || return 1
                printf 'ABORTED\n'; return 0
            fi
            next=RESTORE_QUIESCING;;
        STARTING|ACTIVE|RESTORE_QUIESCING|RESTORE_UNBINDING) next=RESTORE_QUIESCING;;
        RESTORE_FACTORY_START|RESTORE_INSTALLING|RESTORE_STOCK_VERIFIED|RESTORE_DATA_QUIESCING)
            next=RESTORE_FACTORY_START;;
        RESTORE_DATA_RETURNING) next=RESTORE_DATA_QUIESCING;;
        RESTORE_FINAL_START) next=RESTORE_FINAL_START;;
        *) return 1;;
    esac
    apex_coord_transition REBOOTED "$next" || return 1
    printf '%s\n' "$next"
}

# Journal-driven recovery used by the watchdog and the app. ACTIVE is a
# resting state: only an explicit restore request leaves it.
# 0 = nothing to do or restored/aborted; 2 = blocked, evidence retained.
apex_coord_recover()
{
    local phase rc
    phase="$(apex_coord_state)" || return 2
    case "$phase" in NEW|ABORTED|RESTORED) return 0;; esac
    if apex_coord_boot_changed; then
        apex_coord_reconcile_boot || return 2
        phase="$(apex_coord_state)" || return 2
    fi
    case "$phase" in
        PREPARED) apex_coord_transition PREPARED ABORTED || return 2;;
        QUIESCING|QUIESCED|PRESERVING|PRESERVED|BINDING|BOUND|ABORTING|ABORT_STARTING)
            rc=0; apex_coord_abort || rc=$?
            [ "$rc" = 1 ] || return 2;;
        ACTIVE) [ "${1:-}" = restore ] || return 0
            apex_coord_restore || return 2;;
        *) apex_coord_restore || return 2;;
    esac
    [ "$(apex_coord_state)" != ABORTED ] || return 0
    [ "$(apex_coord_state)" = RESTORED ] || [ "$(apex_coord_state)" = ACTIVE ]
}

# ---- tools/apex-platform.sh
# Concrete root-worker adapters for apex-coordinator.sh.
# Exact scope: SM-S928W S928WVLU6EZIF, owner 0, GMS appId 10270, GMS only.
# Store and GSF are never moved, stopped individually, reinstalled or masked.
# Every adapter returns nonzero unless its postcondition was observed.
# No global registry/cache clearing, no lazy unmount, no recursive deletion.

APEX_FINGERPRINT=samsung/e3qcsx/e3q:17/CP2A.260605.016/S928WVLU6EZIF:user/release-keys
APEX_GMS=com.google.android.gms
APEX_GMS_UID=10270
APEX_GMS_TARGET=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk
APEX_GMS_CODEPATH=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000
APEX_XML_TARGET=/apex/com.google.android.gmssystem/etc/permissions/privapp_allowlist_com.google.android.gmssystem.xml
APEX_XML_STOCK_SHA=fb9c9978ca9c77ced6c89025ceb3c50aad559edde3e3072a4f2b6e16971ee322
APEX_BACKING=/product/apex/com.google.android.gmssystem.prodvic.apex
APEX_CACHE_ROOT=/data/system/package_cache
APEX_MICROG_SHA=1094fa60ace2367ac52bd08d1bd4f33fa8144ba930e355121b28234b8ebbf382
APEX_MICROG_VERSION=252432036
APEX_RENAME_SHA=8777dfef24933ee3dda2df1a256b352241680d61145b8a63d7739fe0b688dd2e
APEX_REVIEWED_PERMS='INSTALL_LOCATION_PROVIDER NETWORK_SCAN WATCH_APPOPS'
APEX_IDENTITY_RE='^[[:space:]]*(codePath=|versionCode=|versionName=|userId=|appId=|signatures=|pkgFlags=|privateFlags=)'

apex_sleep() { sleep "$1"; }

# Context values are written once by the activation command and never sourced.
apex_ctx()
{
    local key="$1" file="$APEX_COORD_DIR/context" v
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    v="$(sed -n "s/^$key=//p" "$file")" || return 1
    [ -n "$v" ] && [ "$(printf '%s\n' "$v" | wc -l | tr -d ' ')" = 1 ] || return 1
    printf '%s\n' "$v"
}

apex_platform_epoch()
{
    local f="$APEX_COORD_DIR/epoch"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    cat "$f"
}

apex_platform_same_boot()
{
    local e
    e="$(apex_platform_epoch)" || return 1
    [ -n "$e" ] && [ "$(apex_artifact_boot_id)" = "$e" ]
}

# Decimal st_dev to the major:minor shown in mountinfo. 32-bit arithmetic
# only (mksh); larger encodings are rejected rather than misdecoded.
apex_platform_devno()
{
    local d
    d="$(stat -c %d "$1")" || return 1
    case "$d" in ''|*[!0-9]*) return 1;; esac
    [ "${#d}" -le 9 ] || return 1
    printf '%d:%d\n' $(( (d >> 8) & 4095 )) $(( (d & 255) | ((d >> 12) & 1048320) ))
}

# Load and revalidate the activation context. Helper copies are private and
# hash-pinned at activation; a changed helper blocks every mutation.
apex_platform_load()
{
    local name sha
    apex_data_private "$APEX_COORD_DIR" || return 1
    [ "$(apex_ctx schema)" = 1 ] && [ "$(apex_ctx fingerprint)" = "$APEX_FINGERPRINT" ] || return 1
    [ "$(apex_ctx uid)" = "$APEX_GMS_UID" ] || return 1
    APEX_UID="$APEX_GMS_UID"
    APEX_CODE="$(apex_ctx code)" && APEX_CODE_VAULT="$(apex_ctx code_vault)" &&
        APEX_CE_VAULT="$(apex_ctx ce_vault)" && APEX_DE_VAULT="$(apex_ctx de_vault)" &&
        APEX_TXN="$(apex_ctx txn)" && APEX_BACKUP="$(apex_ctx backup)" || return 1
    [ -f "$APEX_COORD_DIR/paths" ] && [ ! -L "$APEX_COORD_DIR/paths" ] || return 1
    APEX_PATHS="$(cat "$APEX_COORD_DIR/paths")" || return 1
    APEX_POLICY="$APEX_COORD_DIR/bin/apex-fscrypt-policy"
    APEX_RENAME="$APEX_COORD_DIR/bin/apex-rename-noreplace"
    APEX_REMOUNT="$APEX_COORD_DIR/bin/apex-remount-ro"
    apex_data_private "$APEX_COORD_DIR/bin" || return 1
    for name in apex-fscrypt-policy apex-rename-noreplace apex-remount-ro; do
        sha="$(apex_ctx "sha_$name")" || return 1
        [ -f "$APEX_COORD_DIR/bin/$name" ] && [ ! -L "$APEX_COORD_DIR/bin/$name" ] || return 1
        [ "$(apex_pkg_hash "$APEX_COORD_DIR/bin/$name")" = "$sha" ] || return 1
    done
    [ "$(apex_ctx sha_apex-rename-noreplace)" = "$APEX_RENAME_SHA" ] || return 1
    case "$APEX_TXN" in /data/adb/degoogle-txn.*) ;; *) return 1;; esac
    [ "${APEX_TXN%/*}" = /data/adb ] && apex_data_private "$APEX_TXN" || return 1
    export APEX_UID APEX_CODE APEX_CODE_VAULT APEX_CE_VAULT APEX_DE_VAULT APEX_TXN \
        APEX_BACKUP APEX_PATHS APEX_POLICY APEX_RENAME APEX_REMOUNT
}

# ---------------------------------------------------------------- lifecycle

apex_platform_server_pid()
{
    local p
    p="$(pidof system_server 2>/dev/null)" || return 1
    case "$p" in ''|*[!0-9]*) return 1;; esac
    printf '%s\n' "$p"
}

# Any process of the GMS UID, or any process holding GMS code/data open,
# means package writers are not quiescent.
apex_platform_gms_busy()
{
    local proc="${APEX_PROC:-/proc}" p u l code="${APEX_CODE:-/nonexistent}"
    for p in "$proc"/[0-9]*; do
        [ -d "$p" ] || continue
        u="$(sed -n 's/^Uid:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$p/status" 2>/dev/null)" || u=
        [ "$u" != "$APEX_GMS_UID" ] || return 0
        for l in "$p"/cwd "$p"/fd/*; do
            l="$(readlink "$l" 2>/dev/null)" || continue
            case "$l" in
                /data/user/0/$APEX_GMS|/data/user/0/$APEX_GMS/*|\
                /data/user_de/0/$APEX_GMS|/data/user_de/0/$APEX_GMS/*|\
                "$code"|"$code"/*) return 0;;
            esac
        done
    done
    return 1
}

apex_platform_stopped()
{
    [ "$(getprop init.svc.zygote)" = stopped ] && ! apex_platform_server_pid >/dev/null &&
        ! apex_platform_gms_busy
}

apex_platform_guard()
{
    apex_platform_same_boot && apex_platform_stopped
}

apex_platform_quiesce()
{
    local n=0 limit="${APEX_STOP_TIMEOUT:-60}"
    apex_platform_same_boot || return 1
    if ! apex_platform_stopped; then
        stop || return 1
    fi
    while ! apex_platform_stopped; do
        n=$((n+1)); [ "$n" -le "$limit" ] || return 1
        apex_sleep 1
    done
    sync && apex_platform_same_boot
}

# Idempotent: an already running, stable framework satisfies the postcondition.
# Otherwise start once and require one system_server PID for the settle window.
apex_platform_start()
{
    local n=0 pid="" now stable=0 limit="${APEX_START_TIMEOUT:-240}" settle="${APEX_SETTLE:-45}"
    apex_platform_same_boot || return 1
    date +'%m-%d %H:%M:%S.000' > "$APEX_COORD_DIR/start.time" || return 1
    if [ "$(getprop init.svc.zygote)" != running ]; then
        if [ "${1:-}" = stock ]; then
            apex_platform_stopped && apex_platform_all_clear && apex_platform_stopped || return 1
        fi
        start || return 1
    fi
    while [ "$n" -le "$limit" ]; do
        now="$(apex_platform_server_pid)" || now=""
        if [ -n "$now" ] && [ "$now" = "$pid" ] && [ "$(getprop init.svc.zygote)" = running ] &&
            timeout 10 pm path "$APEX_GMS" >/dev/null 2>&1; then
            stable=$((stable+1))
            if [ "$stable" -ge "$settle" ]; then
                printf '%s\n' "$now" > "$APEX_COORD_DIR/server.pid" || return 1
                apex_platform_same_boot
                return $?
            fi
        else
            # A different PID after one was seen means system_server died.
            [ -z "$pid" ] || [ -z "$now" ] || [ "$now" = "$pid" ] || return 1
            stable=0
        fi
        [ -z "$now" ] || pid="$now"
        n=$((n+1))
        apex_sleep 1
    done
    return 1
}

# ---------------------------------------------------------------- mounts

# Bind and seal both payloads in init's namespace. The framework is stopped,
# so a fresh zygote inherits the binds; /apex is private, nothing propagates.
apex_platform_bind_here()
{
    local dev
    [ "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)" ] || return 1
    APEX_TXN_DIR="$APEX_TXN"; APEX_TXN_BOOT="$(apex_platform_epoch)" || return 1
    export APEX_TXN_DIR APEX_TXN_BOOT
    dev="$(apex_ctx stage_dev)" || return 1
    [ "$(apex_txn_id "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_id)" ] &&
        [ "$(apex_txn_id "$APEX_XML_TARGET")" = "$(apex_ctx stock_xml_id)" ] || return 1
    apex_txn_bind "$APEX_TXN/GmsCore.apk" "$APEX_GMS_TARGET" "$dev" \
        "/adb/${APEX_TXN##*/}/GmsCore.apk" "$APEX_REMOUNT" || return 1
    apex_txn_bind "$APEX_TXN/permissions.xml" "$APEX_XML_TARGET" "$dev" \
        "/adb/${APEX_TXN##*/}/permissions.xml" "$APEX_REMOUNT" || return 1
    [ "$(apex_pkg_hash "$APEX_GMS_TARGET")" = "$APEX_MICROG_SHA" ] &&
        [ "$(apex_pkg_hash "$APEX_XML_TARGET")" = "$(apex_ctx xml_sha)" ]
}

# Undo inside one namespace. Init's namespace is journaled; other namespaces
# use the read-only ownership check. Mount identities (st_dev) are only
# comparable within the activation boot: after a full reboot every bind is
# gone, so a row is a failure and stock content is checked by hash in init.
apex_platform_undo_here()
{
    local kind="$1" dev root key target source stock row same=1
    apex_platform_entered_ok || return 1
    dev="$(apex_ctx stage_dev)" || return 1
    [ "$(apex_artifact_boot_id)" = "$(apex_ctx id_boot)" ] || same=0
    for key in permissions gms; do
        case "$key" in
            gms) target="$APEX_GMS_TARGET"; source="$APEX_TXN/GmsCore.apk"; stock="$(apex_ctx stock_apk_id)";;
            permissions) target="$APEX_XML_TARGET"; source="$APEX_TXN/permissions.xml"; stock="$(apex_ctx stock_xml_id)";;
        esac
        [ -n "$stock" ] || return 1
        root="/adb/${APEX_TXN##*/}/${source##*/}"
        row="$(apex_txn_row "$target")" || return 1
        if [ "$same" = 0 ]; then
            [ -z "$row" ] || return 1
        elif [ "$kind" = init ] && [ -n "$row" ]; then
            APEX_TXN_DIR="$APEX_TXN"; APEX_TXN_BOOT="$(apex_platform_epoch)" || return 1
            export APEX_TXN_DIR APEX_TXN_BOOT
            apex_txn_undo "$source" "$target" "$dev" "$root" "$stock" || return 1
        elif [ "$kind" != init ] && [ -z "$row" ] && [ ! -e "$target" ] && [ ! -L "$target" ]; then
            # Bootstrap-style views without this APEX hold nothing to undo.
            continue
        else
            apex_ns_undo_one "$source" "$target" "$dev" "$root" "$stock" || return 1
        fi
    done
}

# Every subcommand run through nsenter first proves it is in the namespace
# the inventory named; a reused PID or descriptor fails closed.
apex_platform_entered_ok()
{
    [ -n "${APEX_EXPECT_NS:-}" ] && [ "$(readlink /proc/self/ns/mnt)" = "$APEX_EXPECT_NS" ]
}

# Rows for either target in this namespace, then any nsfs mount-namespace
# pins visible here ("pin mnt:[id]").
apex_platform_rows_here()
{
    apex_platform_entered_ok || return 1
    awk -v a="$APEX_GMS_TARGET" -v b="$APEX_XML_TARGET" '
        $5==a || $5==b {n++}
        { for (i=7;i<=NF && $i!="-";i++); if ($(i+1)=="nsfs" && $4 ~ /^mnt:\[[0-9]+\]$/) pins[$4]=1 }
        END { print n+0; for (p in pins) print "pin " p }' "${APEX_TXN_MOUNTINFO:-/proc/self/mountinfo}"
}

# Run a worker subcommand inside the namespace referenced by an nsenter path.
apex_platform_in_ns()
{
    local entry="$1" ns="$2"; shift 2
    APEX_EXPECT_NS="$ns" nsenter --mount="$entry" -- sh "$APEX_WORKER" "$@"
}

apex_platform_in_init()
{
    local ns
    ns="$(readlink /proc/1/ns/mnt)" || return 1
    apex_platform_in_ns /proc/1/ns/mnt "$ns" "$@"
}

apex_platform_init_rows()
{
    local out
    out="$(apex_platform_in_init _ns-rows)" || return 1
    printf '%s\n' "$out" | head -n 1
}

# Complete sweep: every reachable namespace has zero rows and every nsfs pin
# seen from inside any of them is itself in the inventory.
apex_platform_all_clear()
{
    local inv ns entry out pin
    inv="$(apex_ns_inventory)" || return 1
    while IFS=' ' read -r ns entry; do
        [ -n "$ns" ] || continue
        out="$(apex_platform_in_ns "$entry" "$ns" _ns-rows)" || return 1
        [ "$(printf '%s\n' "$out" | head -n 1)" = 0 ] || return 1
        for pin in $(printf '%s\n' "$out" | sed -n 's/^pin //p'); do
            printf '%s\n' "$inv" | grep -Fq "$pin " || return 1
        done
    done <<EOF
$inv
EOF
}

# Namespace-aware removal. Non-init namespaces first, init last, then a fresh
# complete sweep must show zero rows everywhere.
apex_platform_unbind()
{
    local inv init ns entry round=0
    apex_platform_guard || return 1
    init="$(readlink /proc/1/ns/mnt)" || return 1
    while [ "$round" -lt 2 ]; do
        round=$((round+1))
        inv="$(apex_ns_inventory)" || return 1
        while IFS=' ' read -r ns entry; do
            [ -n "$ns" ] && [ "$ns" != "$init" ] || continue
            apex_platform_in_ns "$entry" "$ns" _ns-undo || return 1
        done <<EOF
$inv
EOF
        apex_platform_in_init _init-undo || return 1
    done
    apex_platform_guard && apex_platform_all_clear
}

apex_platform_bind()
{
    apex_platform_guard || return 1
    apex_platform_in_init _init-bind || return 1
    apex_platform_guard
}

# Start stock Android. If the framework is stopped, a complete sweep must
# first prove no bind survives anywhere.
apex_platform_start_stock()
{
    apex_platform_start stock
}

# ---------------------------------------------------------------- cache

# While any bind row exists the stock GMS parser-cache entry must be the exact
# pre-activation bytes. A non-stock entry is moved aside (never deleted) only
# with the framework stopped and a complete sweep showing no binds; absence
# is safe because the next scan reparses the genuine stock APK.
apex_platform_cache()
{
    local expected file current
    expected="$(cat "$APEX_COORD_DIR/cache.expected")" || return 1
    if apex_stock_cache_verify "$APEX_CACHE_ROOT" "$APEX_BACKING" "$expected"; then
        return 0
    fi
    apex_platform_guard && apex_platform_all_clear || return 1
    current="$(apex_cache_plan "$APEX_CACHE_ROOT")" || return 1
    current="$(printf '%s\n' "$current" | grep '/PrebuiltGmsCoreVic@362204000-' || true)"
    [ -n "$current" ] || return 0
    [ "$(printf '%s\n' "$current" | wc -l | tr -d ' ')" = 1 ] || return 1
    file="$APEX_CODE_VAULT/cache.$(date +%s).${current##*/}"
    apex_data_absent "$file" || return 1
    printf 'CACHE_ASIDE %s %s\n' "$current" "$file" >> "$APEX_COORD_DIR/events" || return 1
    sync && "$APEX_RENAME" "$current" "$file" && sync || return 1
    apex_data_absent "$current"
}

# ---------------------------------------------------------------- verification

apex_platform_dump()
{
    local pkg="$1" out="$2"
    timeout 30 dumpsys package "$pkg" > "$out" || return 1
    grep -Fq "Package [$pkg]" "$out"
}

# Active (non-hidden) GMS block of a dumpsys file running the microG payload.
apex_platform_microg_identity()
{
    local file="$1" stock_sig="$2"
    awk -v uid="$APEX_GMS_UID" -v ver="$APEX_MICROG_VERSION" -v code="$APEX_GMS_CODEPATH" \
        -v sig="$stock_sig" -v perms="$APEX_REVIEWED_PERMS" '
        BEGIN { np=split(perms, want, " ") }
        /^Hidden system packages:/ { hidden=1; active=0 }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { if (!hidden) {active=1; n++} else active=0 }
        !active { next }
        /^[[:space:]]*appId=/ { v=$0; sub(/^[[:space:]]*appId=/,"",v); if (v==uid) id++; else bad=1 }
        /^[[:space:]]*sharedUser=/ { bad=1 }
        /^[[:space:]]*codePath=/ { v=$0; sub(/^[[:space:]]*codePath=/,"",v); if (v==code) cp++; else bad=1 }
        /^[[:space:]]*versionCode=/ { v=$0; sub(/^[[:space:]]*versionCode=/,"",v); split(v,a," "); if (a[1]==ver) vc++; else bad=1 }
        /^[[:space:]]*apexModuleName=com[.]google[.]android[.]gmssystem$/ { am++ }
        /^[[:space:]]*pkgFlags=/ { if ($0 ~ /UPDATED_SYSTEM_APP/) bad=1 }
        /^[[:space:]]*privateFlags=/ { if ($0 ~ /(^|[[:space:]])PRIVILEGED([[:space:]]|]|$)/) priv++ }
        /^[[:space:]]*signatures=/ { if (sig != "" && index($0, sig)) bad=1; s++ }
        {
            for (i=1;i<=np;i++)
                if ($0 ~ ("^[[:space:]]*android[.]permission[.]" want[i] ": granted=true")) got[want[i]]=1
        }
        END {
            for (i=1;i<=np;i++) if (!got[want[i]]) bad=1
            exit !(n==1 && id==1 && cp==1 && vc==1 && am>=1 && priv>=1 && s>=1 && !bad)
        }' "$file"
}

# Factory stock after unbind: APEX code path, no update, exact stock APK.
apex_platform_factory_identity()
{
    awk -v uid="$APEX_GMS_UID" -v code="$APEX_GMS_CODEPATH" '
        /^Hidden system packages:/ { hidden=1; active=0 }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { if (!hidden) {active=1; n++} else active=0 }
        !active { next }
        /^[[:space:]]*appId=/ { v=$0; sub(/^[[:space:]]*appId=/,"",v); if (v==uid) id++; else bad=1 }
        /^[[:space:]]*sharedUser=/ { bad=1 }
        /^[[:space:]]*codePath=/ { v=$0; sub(/^[[:space:]]*codePath=/,"",v); if (v==code) cp++; else bad=1 }
        /^[[:space:]]*pkgFlags=/ { if ($0 ~ /UPDATED_SYSTEM_APP/) bad=1 }
        END { exit !(n==1 && id==1 && cp==1 && !bad) }' "$1"
}

apex_platform_log_check()
{
    local log="$1"
    grep -Eq 'Expected better com[.]google[.]android[.]gms' "$log" &&
        grep -Eq 'com[.]google[.]android[.]gms.*signature changed; retaining data' "$log" || return 1
    ! grep -Eq 'Ignoring unexpected fallback path|Failed to parse original system package|not in privileged permission allowlist' "$log" &&
        ! grep -E 'no longer exists|Deleting invalid package|Destroying' "$log" | grep -Fq "$APEX_GMS"
}

# Stable identity lines. PackageSignatures{<identityHashCode> ...} changes on
# every system_server start and must not be compared across restarts.
apex_platform_identity_lines()
{
    grep -E "$APEX_IDENTITY_RE" "$1" | sed 's/PackageSignatures{[0-9a-f]* /PackageSignatures{ /'
}

apex_platform_accounts_ok()
{
    local now
    now="$(apex_platform_accounts)" || {
        printf 'ACCOUNTS_UNREADABLE\n' >> "$APEX_COORD_DIR/events"; return 1; }
    [ "$now" = "$(apex_ctx accounts)" ] && return 0
    printf 'ACCOUNTS_CHANGED expected=%s observed=%s\n' "$(apex_ctx accounts)" "$now" >> "$APEX_COORD_DIR/events"
    return 1
}

# "<count>:<sha256>" of the sorted Google account (name,type) entries from a
# complete, successful owner-only dump. Only the hash is stored.
apex_platform_accounts()
{
    local f="$APEX_COORD_DIR/.accounts" list n
    if ! timeout 30 dumpsys account > "$f" 2>/dev/null; then rm -f "$f"; return 1; fi
    # dumpsys reports a service timeout in its output and still exits 0.
    if grep -Eq 'DUMP TIMEOUT|Can.t find service' "$f"; then rm -f "$f"; return 1; fi
    [ "$(grep -c '^User UserInfo{' "$f")" = 1 ] && grep -q '^User UserInfo{0:' "$f" || { rm -f "$f"; return 1; }
    # Exactly the declared number of account rows must follow the owner's
    # "Accounts: N" header; a truncated dump fails instead of matching.
    list="$(awk '
        /^User UserInfo\{0:/ { user=1; next }
        user && !seen && /^[[:space:]]+Accounts: [0-9]+$/ { want=$2+0; seen=1; if (want==0) done=1; next }
        seen && !done {
            if ($0 !~ /^[[:space:]]+Account \{name=.*, type=[^}]*\}$/) { bad=1; exit }
            n++; if ($0 ~ /, type=com[.]google\}$/) { sub(/^[[:space:]]+/, ""); print }
            if (n==want) done=1
        }
        END { exit !(seen && done && !bad) }' "$f")" || { rm -f "$f"; return 1; }
    list="$(printf '%s\n' "$list" | sed '/^$/d' | LC_ALL=C sort -u)"
    rm -f "$f"
    if [ -z "$list" ]; then n=0; else n="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"; fi
    printf '%s:%s\n' "$n" "$(printf '%s\n' "$list" | sha256sum | cut -d' ' -f1)"
}

# Store and GSF must keep their exact code/signature identity.
apex_platform_others_unchanged()
{
    local pkg tmp
    tmp="$APEX_COORD_DIR/.others"
    for pkg in com.android.vending com.google.android.gsf; do
        apex_platform_dump "$pkg" "$tmp" || return 1
        apex_platform_identity_lines "$tmp" > "$tmp.id" || return 1
        cmp -s "$tmp.id" "$APEX_COORD_DIR/identity.$pkg" || return 1
    done
    rm -f "$tmp" "$tmp.id"
}

apex_platform_verify_microg()
{
    local d="$APEX_COORD_DIR"
    apex_platform_same_boot || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.microg" || return 1
    apex_platform_microg_identity "$d/dump.microg" "$(apex_ctx stock_sig)" || return 1
    [ "$(apex_platform_in_init _hash "$APEX_GMS_TARGET")" = "$APEX_MICROG_SHA" ] || return 1
    timeout 30 logcat -d -b all -t "$(cat "$d/start.time")" > "$d/log.microg" 2>/dev/null || return 1
    apex_platform_log_check "$d/log.microg" || return 1
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# No bind in init and both APEX targets expose the exact stock bytes.
apex_platform_stock_targets_ok()
{
    [ "$(apex_platform_init_rows)" = 0 ] &&
        [ "$(apex_platform_in_init _hash "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_sha)" ] &&
        [ "$(apex_platform_in_init _hash "$APEX_XML_TARGET")" = "$APEX_XML_STOCK_SHA" ]
}

apex_platform_verify_factory()
{
    local d="$APEX_COORD_DIR" raw paths
    apex_platform_stock_targets_ok || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.factory" || return 1
    apex_platform_factory_identity "$d/dump.factory" && return 0
    # The verified stock update is also acceptable (nothing was moved).
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    apex_stock_update_identity "$d/dump.factory" "$APEX_GMS_UID" "$(apex_ctx version)" &&
        apex_stock_update_verify_files "$APEX_BACKUP/$APEX_GMS" "$paths"
}

apex_platform_verify_stock()
{
    local d="$APEX_COORD_DIR" raw paths
    apex_platform_stock_targets_ok || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.stock" || return 1
    apex_stock_update_identity "$d/dump.stock" "$APEX_GMS_UID" "$(apex_ctx version)" || return 1
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    apex_stock_update_verify_files "$APEX_BACKUP/$APEX_GMS" "$paths" || return 1
    apex_platform_others_unchanged
}

# Restore the saved update through PackageInstaller sessions, streamed from
# the root-private, hash-verified copies. Never move the old code directory.
apex_platform_reinstall()
{
    local apks out sid f installer size
    if apex_platform_verify_stock; then return 0; fi
    apks="$(apex_stock_update_paths "$APEX_BACKUP")" || return 1
    installer="$(apex_ctx installer)" || return 1
    case "$installer" in
        none) out="$(timeout 60 pm install-create -r --user 0)" || return 1;;
        com.android.vending) out="$(timeout 60 pm install-create -r --user 0 -i "$installer")" || return 1;;
        *) return 1;;
    esac
    sid="$(printf '%s\n' "$out" | sed -n 's/^Success: created install session \[\([0-9][0-9]*\)\]$/\1/p')"
    [ -n "$sid" ] || return 1
    printf 'INSTALL_SESSION %s\n' "$sid" >> "$APEX_COORD_DIR/events"
    for f in $apks; do
        size="$(stat -c %s "$f")" || { pm install-abandon "$sid" >/dev/null 2>&1; return 1; }
        if ! timeout 300 pm install-write -S "$size" "$sid" "${f##*/}" - < "$f" >/dev/null; then
            pm install-abandon "$sid" >/dev/null 2>&1; return 1
        fi
    done
    out="$(timeout 300 pm install-commit "$sid")" || return 1
    printf '%s\n' "$out" | grep -qx 'Success' || return 1
    apex_platform_verify_stock
}

# The returned directories are the exact stock inodes with the stock owner.
apex_platform_verify_return()
{
    local cls src file vault
    for cls in ce de; do
        src="$(apex_data_plan_path "$cls" 0 "$APEX_GMS")" || return 1
        file="$APEX_COORD_DIR/$cls.$APEX_GMS"
        if apex_data_absent "$file"; then
            # Never moved: the live directory is still the stock one.
            case "$cls" in ce) vault="$APEX_CE_VAULT";; de) vault="$APEX_DE_VAULT";; esac
            apex_data_absent "$vault/$APEX_GMS" && [ -d "$src" ] || return 1
            continue
        fi
        [ -f "$file" ] && [ ! -L "$file" ] || return 1
        [ "$(sed -n 's/^state=//p' "$file")" = RETURNED ] || return 1
        [ "$(apex_data_identity "$src")" = "$(sed -n 's/^identity=//p' "$file")" ] || return 1
        case "$(stat -c '%u:%g' "$src")" in "$APEX_GMS_UID:$APEX_GMS_UID") ;; *) return 1;; esac
    done
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# ---------------------------------------------------------------- preflight

# Revalidate everything that can change between staging and quiescence.
apex_platform_preflight()
{
    local raw paths users
    [ "$(id -u)" = 0 ] && [ "$(getenforce)" = Enforcing ] || return 1
    [ "$(getprop ro.build.fingerprint)" = "$APEX_FINGERPRINT" ] || return 1
    apex_platform_same_boot || return 1
    users="$(timeout 20 pm list users)" || return 1
    [ "$(printf '%s\n' "$users" | grep -c 'UserInfo{')" = 1 ] &&
        printf '%s\n' "$users" | grep -q 'UserInfo{0:' || return 1
    [ "$(settings get global airplane_mode_on)" = 1 ] || return 1
    apex_pkg_verify_snapshot "$APEX_GMS" "$APEX_BACKUP" || return 1
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    [ "$paths" = "$APEX_PATHS" ] || return 1
    [ "$(apex_code_validate "$APEX_GMS" "$paths" "$APEX_CODE_VAULT" "$APEX_POLICY")" = "$APEX_CODE" ] || return 1
    apex_platform_dump "$APEX_GMS" "$APEX_COORD_DIR/dump.preflight" || return 1
    apex_stock_update_identity "$APEX_COORD_DIR/dump.preflight" "$APEX_GMS_UID" "$(apex_ctx version)" || return 1
    apex_stock_cache_verify "$APEX_CACHE_ROOT" "$APEX_BACKING" "$(cat "$APEX_COORD_DIR/cache.expected")" || return 1
    # The APEX package directory must hold exactly one APK (no splits).
    [ "$(cd "$APEX_GMS_CODEPATH" && ls -d -- *.apk)" = PrebuiltGmsCoreVic.apk ] || return 1
    [ "$(apex_txn_id "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_id)" ] &&
        [ "$(apex_txn_id "$APEX_XML_TARGET")" = "$(apex_ctx stock_xml_id)" ] || return 1
    [ "$(apex_pkg_hash "$APEX_TXN/GmsCore.apk")" = "$APEX_MICROG_SHA" ] &&
        [ "$(apex_pkg_hash "$APEX_TXN/permissions.xml")" = "$(apex_ctx xml_sha)" ] || return 1
    [ "$(apex_platform_init_rows)" = 0 ] || return 1
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# Candidate APEX allowlist = exact stock bytes plus the three reviewed lines,
# each once, inside the GMS block. Anything else is rejected.
apex_platform_xml_candidate_ok()
{
    local candidate="$1" stock_sha="$2" re p
    re='^[[:space:]]*<permission name="android[.]permission[.](INSTALL_LOCATION_PROVIDER|NETWORK_SCAN|WATCH_APPOPS)"/>[[:space:]]*$'
    [ "$(grep -Ec "$re" "$candidate")" = 3 ] || return 1
    for p in $APEX_REVIEWED_PERMS; do
        [ "$(grep -c "\"android[.]permission[.]$p\"" "$candidate")" = 1 ] || return 1
    done
    [ "$(grep -Ev "$re" "$candidate" | sha256sum | cut -d' ' -f1)" = "$stock_sha" ] || return 1
    awk -v re="$re" '
        /<privapp-permissions[[:space:]]+package="com[.]google[.]android[.]gms"/ { inblk=1 }
        $0 ~ re { if (inblk) ok++; else bad=1 }
        /<\/privapp-permissions>/ { inblk=0 }
        END { exit !(ok==3 && !bad) }' "$candidate"
}

# ---- tools/apex-worker.body.sh
# Android 17 GMS APEX worker entrypoint. Appended after the reviewed libraries
# by tools/apex-worker-assemble.sh; the app ships the assembled asset.
#
# App-facing: status (read-only), recover, restore. Both mutating commands
# only resume the journaled coordinator in a detached supervisor because
# stopping the framework also kills the app and any terminal.
# activate exists solely for the supervised GMS-only device test. The app
# never invokes it and it refuses every configuration except the exact one.

APEX_COORD_DIR="${APEX_COORD_DIR:-/data/adb/degoogle-apex}"
APEX_ACTIVATE_TOKEN=--supervised-gms-only-test

apex_worker_emit() { printf '%s=%s\n' "$1" "$2"; }

apex_worker_starttime()
{
    local line rest
    line="$(cat "${APEX_PROC:-/proc}/$1/stat" 2>/dev/null)" || return 1
    rest="${line##*) }"
    [ "$rest" != "$line" ] || return 1
    printf '%s\n' "$rest" | awk '{print $20}'
}

# Kernel-held exclusive lock on fd 9, outside the transaction directory so
# staging, discard, recovery and the watchdog share it. It is released only
# when the holder and every child that inherited fd 9 have exited, so a dead
# supervisor never leaves a stale lock and a reused PID cannot hold it.
APEX_LOCK_FILE="${APEX_LOCK_FILE:-/data/adb/degoogle-apex.lock}"

apex_worker_lock()
{
    local n=0 me="${APEX_SELF_PID:-$$}"
    if [ "${APEX_LOCK_INHERITED:-0}" = 1 ]; then
        # The launcher passed its held lock on fd 9 (same open file
        # description), so there is no unlocked gap between them.
        unset APEX_LOCK_INHERITED
        flock -n 9 9>&9 || return 1
    else
        (umask 077; : >> "$APEX_LOCK_FILE") || return 1
        exec 9>>"$APEX_LOCK_FILE" || return 1
    fi
    until flock -n 9 9>&9; do
        n=$((n+1))
        if [ "$n" -ge "${APEX_LOCK_TRIES:-10}" ]; then exec 9>&-; return 1; fi
        apex_sleep 1
    done
    if apex_data_private "$APEX_COORD_DIR"; then
        printf '%s %s\n' "$me" "$(apex_worker_starttime "$me")" > "$APEX_COORD_DIR/owner"
    fi
    return 0
}

apex_worker_unlock()
{
    exec 9>&-
}

# Read-only probe: true while any process holds the lock.
apex_worker_lock_alive()
{
    [ -f "$APEX_LOCK_FILE" ] || return 1
    ! ( exec 8>>"$APEX_LOCK_FILE" && flock -n 8 8>&8 ) 2>/dev/null
}

apex_worker_result()
{
    (umask 077; printf '%s\n' "$1" > "$APEX_COORD_DIR/result.tmp") &&
        mv -f "$APEX_COORD_DIR/result.tmp" "$APEX_COORD_DIR/result" && sync
}

# Read-only protocol for the app. Never transitions state.
apex_worker_status()
{
    local phase action=NONE running=0 changed=0 result=""
    apex_worker_emit APEX_WORKER_SCHEMA 1
    if [ "$(getprop ro.build.fingerprint)" = "$APEX_FINGERPRINT" ]; then
        apex_worker_emit APEX_SCOPE SUPPORTED
    else
        apex_worker_emit APEX_SCOPE UNSUPPORTED
    fi
    if apex_data_absent "$APEX_COORD_DIR"; then
        apex_worker_emit APEX_TXN NONE
        apex_worker_emit APEX_ACTION NONE
        return 0
    fi
    if ! phase="$(apex_coord_state)" || [ -z "$phase" ]; then
        apex_worker_emit APEX_TXN CORRUPT
        apex_worker_emit APEX_ACTION BLOCKED
        return 0
    fi
    apex_worker_lock_alive && running=1
    apex_coord_boot_changed && changed=1
    [ -f "$APEX_COORD_DIR/result" ] && result="$(head -n 1 "$APEX_COORD_DIR/result")"
    case "$phase" in
        ABORTED|RESTORED) action=NONE;;
        NEW) action=BLOCKED;;
        ACTIVE) action=RESTORE_OPTIONAL;;
        *) action=RESTORE_REQUIRED;;
    esac
    [ "$running" = 0 ] || action=WAIT
    apex_worker_emit APEX_TXN PRESENT
    apex_worker_emit APEX_PHASE "$phase"
    apex_worker_emit APEX_BOOT_CHANGED "$changed"
    apex_worker_emit APEX_RUNNING "$running"
    apex_worker_emit APEX_RESULT "$result"
    apex_worker_emit APEX_ACTION "$action"
    # microG's deflated native libraries are never extracted for a
    # non-updated system app; Cronet/Conscrypt/maps features are unavailable.
    [ "$phase" != ACTIVE ] || apex_worker_emit APEX_LIMITATION NATIVE_LIBS_UNAVAILABLE
}

apex_worker_require_scope()
{
    [ "$(id -u)" = 0 ] || { echo 'FAIL: root required' >&2; return 1; }
    command -v flock >/dev/null 2>&1 || { echo 'FAIL: flock unavailable' >&2; return 1; }
    [ "$(getprop ro.build.fingerprint)" = "$APEX_FINGERPRINT" ] ||
        { echo 'FAIL: unvalidated firmware' >&2; return 1; }
}

# Atomic self-copy; a running supervisor keeps its old inode.
apex_worker_install_self()
{
    local self="$1" tmp
    [ -f "$self" ] && [ ! -L "$self" ] || return 1
    if [ -f "$APEX_WORKER" ] && cmp -s "$self" "$APEX_WORKER"; then return 0; fi
    tmp="$(mktemp "$APEX_COORD_DIR/.worker.XXXXXX")" || return 1
    cat "$self" > "$tmp" && chmod 0700 "$tmp" && mv -f "$tmp" "$APEX_WORKER" && sync
}

apex_worker_launch()
{
    local mode="$1" self="$2" phase
    apex_worker_require_scope || return 1
    apex_data_private "$APEX_COORD_DIR" || { echo 'FAIL: no APEX transaction' >&2; return 1; }
    APEX_LOCK_TRIES=1 apex_worker_lock || { echo 'FAIL: worker already running' >&2; return 1; }
    # Under the lock: a NEW (unstarted) transaction belongs to discard, not
    # recovery, and the self-copy cannot race another worker.
    phase="$(apex_coord_state)" && [ "$phase" != NEW ] && apex_worker_install_self "$self" ||
        { apex_worker_unlock; echo 'FAIL: transaction not recoverable from here' >&2; return 1; }
    APEX_LOCK_INHERITED=1 setsid sh "$APEX_WORKER" _supervise "$mode" 9>&9 </dev/null >>"$APEX_COORD_DIR/worker.log" 2>&1 &
    apex_worker_unlock
    apex_worker_emit APEX_LAUNCHED "$mode"
}

apex_worker_detach_from_app()
{
    echo -1000 > /proc/self/oom_score_adj 2>/dev/null || true
    [ -w /sys/fs/cgroup/cgroup.procs ] && echo "${APEX_SELF_PID:-$$}" > /sys/fs/cgroup/cgroup.procs 2>/dev/null
    return 0
}

apex_worker_supervise()
{
    local mode="$1" rc=0 me
    apex_worker_detach_from_app
    apex_worker_lock || { echo 'worker lock held' >&2; return 3; }
    trap 'apex_worker_unlock' EXIT
    trap 'exit 4' HUP INT TERM
    me="${APEX_SELF_PID:-$$}"
    if ! apex_platform_load; then
        apex_worker_result BLOCKED:context
        return 2
    fi
    case "$mode" in
        activate|recover|restore)
            setsid sh "$APEX_WORKER" _watchdog 9>&- </dev/null >>"$APEX_COORD_DIR/worker.log" 2>&1 &;;
        watchdog-recover) ;;
        *) return 2;;
    esac
    case "$mode" in
        activate) apex_coord_activate || rc=$?;;
        restore) apex_coord_recover restore || rc=$?;;
        recover|watchdog-recover) apex_coord_recover || rc=$?;;
    esac
    case "$rc" in
        0) apex_worker_result "OK:$(apex_coord_state)";;
        1) apex_worker_result "ABORTED:$(apex_coord_state)";;
        *) apex_worker_result "BLOCKED:$(apex_coord_state)";;
    esac
    return "$rc"
}

# Independent of the app and the supervisor; never holds fd 9 itself until it
# takes over. If the lock is free while the journal is mid-transaction, the
# supervisor and every child holding the lock are gone: run one
# journal-driven recovery under the lock and exit. A supervisor that keeps
# the framework stopped past the deadline is only recorded, never signalled:
# a shell cannot signal a PID without a reuse race, and every platform step
# has its own timeout. A reboot clears binds safely while the cache rule holds.
apex_worker_watchdog()
{
    local phase stopped_since="" now noted=0 rc deadline="${APEX_STOP_DEADLINE:-900}"
    while :; do
        apex_sleep "${APEX_WATCH_INTERVAL:-5}"
        phase="$(apex_coord_state)" || return 1
        case "$phase" in NEW|ABORTED|RESTORED|ACTIVE) return 0;; esac
        if apex_worker_lock_alive; then
            if [ "$(getprop init.svc.zygote)" = stopped ]; then
                now="$(date +%s)"
                [ -n "$stopped_since" ] || stopped_since="$now"
                if [ "$noted" = 0 ] && [ $((now - stopped_since)) -gt "$deadline" ]; then
                    printf 'WATCHDOG_DEADLINE %s\n' "$phase" >> "$APEX_COORD_DIR/events"
                    noted=1
                fi
            else
                stopped_since=""
            fi
            continue
        fi
        printf 'WATCHDOG_RECOVER %s\n' "$phase" >> "$APEX_COORD_DIR/events"
        rc=0; APEX_LOCK_TRIES=1 apex_worker_supervise watchdog-recover || rc=$?
        # Lost the race to another worker: keep watching, never run twice.
        [ "$rc" = 3 ] && continue
        return "$rc"
    done
}

# Supervised device test only. Creates private staging and the activation
# context, then hands over to the detached supervisor.
apex_worker_activate()
{
    APEX_STAGED=""
    apex_worker_require_scope || return 1
    apex_worker_lock || { echo 'FAIL: worker lock held' >&2; return 1; }
    if apex_worker_stage "$@"; then
        APEX_LOCK_INHERITED=1 setsid sh "$APEX_WORKER" _supervise activate 9>&9 </dev/null >>"$APEX_COORD_DIR/worker.log" 2>&1 &
        apex_worker_unlock
        apex_worker_emit APEX_LAUNCHED activate
        echo "Supervisor started. Watch: sh $APEX_WORKER status ; log: $APEX_COORD_DIR/worker.log" >&2
        return 0
    fi
    apex_worker_unstage
    apex_worker_unlock
    return 1
}

# Remove only what a failed staging created: named files and empty dirs.
# Nothing has been moved, mounted or stopped at this point.
apex_worker_unstage()
{
    local d
    for d in $APEX_STAGED; do
        case "$d" in
            /data/adb/degoogle-txn.*) rm -f "$d/GmsCore.apk" "$d/permissions.xml"; rmdir "$d";;
            /data/adb/degoogle-code.*|/data/misc_ce/0/degoogle-apex.*|/data/misc_de/0/degoogle-apex.*) rmdir "$d";;
            "$APEX_COORD_DIR")
                rm -f "$d"/bin/apex-fscrypt-policy "$d"/bin/apex-rename-noreplace "$d"/bin/apex-remount-ro
                rmdir "$d/bin"
                rm -f "$d"/context "$d"/paths "$d"/cache.expected "$d"/worker.sh "$d"/identity.*                     "$d"/dump.* "$d"/.worker.* "$d"/.others* "$d"/epoch "$d"/worker.log "$d"/result                     "$d"/events "$d"/start.time "$d"/owner "$d"/.accounts
                rmdir "$d";;
        esac
    done 2>/dev/null
    return 0
}

apex_worker_stage()
{
    local backup="$1" payload="$2" helpers="$3" self="$4"
    local name sha txn code_vault ce_vault de_vault raw paths code dump
    apex_worker_require_scope || return 1
    [ "$(getenforce)" = Enforcing ] || { echo 'FAIL: SELinux must be enforcing' >&2; return 1; }
    apex_data_absent "$APEX_COORD_DIR" || { echo 'FAIL: an APEX transaction already exists' >&2; return 1; }
    [ "$(settings get global airplane_mode_on)" = 1 ] || { echo 'FAIL: enable airplane mode first' >&2; return 1; }
    case "$backup" in /data/adb/degoogle-apex-backup.*) ;; *) echo 'FAIL: backup path' >&2; return 1;; esac
    apex_stock_update_paths "$backup" >/dev/null || { echo 'FAIL: stock update backup unverified' >&2; return 1; }
    for name in apex-fscrypt-policy apex-rename-noreplace apex-remount-ro; do
        [ -f "$helpers/$name" ] && [ ! -L "$helpers/$name" ] || { echo "FAIL: helper $name" >&2; return 1; }
    done
    [ "$(apex_pkg_hash "$helpers/apex-rename-noreplace")" = "$APEX_RENAME_SHA" ] ||
        { echo 'FAIL: rename helper hash' >&2; return 1; }
    [ "$(apex_pkg_hash "$payload/GmsCore.apk")" = "$APEX_MICROG_SHA" ] ||
        { echo 'FAIL: microG payload hash' >&2; return 1; }
    [ "$(apex_pkg_hash "$APEX_XML_TARGET")" = "$APEX_XML_STOCK_SHA" ] &&
        apex_platform_xml_candidate_ok "$payload/permissions.xml" "$APEX_XML_STOCK_SHA" ||
        { echo 'FAIL: APEX allowlist candidate' >&2; return 1; }

    umask 077
    mkdir "$APEX_COORD_DIR" || return 1
    APEX_STAGED="$APEX_COORD_DIR"
    # Checked after creating the directory; the legacy backend checks this
    # directory after taking its lock, so at least one side sees the other.
    if [ -e "${APEX_LEGACY_LOCK:-/data/local/tmp/degoogle.lockdir}" ]; then
        echo 'FAIL: a legacy DeGoogle operation is in progress' >&2; return 1
    fi
    chmod 0700 "$APEX_COORD_DIR" && mkdir "$APEX_COORD_DIR/bin" || return 1
    for name in apex-fscrypt-policy apex-rename-noreplace apex-remount-ro; do
        cp "$helpers/$name" "$APEX_COORD_DIR/bin/$name" && chmod 0700 "$APEX_COORD_DIR/bin/$name" || return 1
    done
    apex_worker_install_self "$self" || return 1
    txn="$(mktemp -d /data/adb/degoogle-txn.XXXXXX)" || return 1
    APEX_STAGED="$txn $APEX_STAGED"
    code_vault="$(mktemp -d /data/adb/degoogle-code.XXXXXX)" || return 1
    APEX_STAGED="$code_vault $APEX_STAGED"
    ce_vault="$(mktemp -d /data/misc_ce/0/degoogle-apex.XXXXXX)" || return 1
    APEX_STAGED="$ce_vault $APEX_STAGED"
    de_vault="$(mktemp -d /data/misc_de/0/degoogle-apex.XXXXXX)" || return 1
    APEX_STAGED="$de_vault $APEX_STAGED"
    chmod 0700 "$txn" "$code_vault" "$ce_vault" "$de_vault" || return 1
    cp "$payload/GmsCore.apk" "$txn/GmsCore.apk" && cp "$payload/permissions.xml" "$txn/permissions.xml" || return 1
    chown 1000:1000 "$txn/GmsCore.apk" "$txn/permissions.xml" && chmod 0644 "$txn/GmsCore.apk" "$txn/permissions.xml" &&
        chcon "$(stat -c %C "$APEX_GMS_TARGET")" "$txn/GmsCore.apk" &&
        chcon "$(stat -c %C "$APEX_XML_TARGET")" "$txn/permissions.xml" || return 1
    [ "$(apex_pkg_hash "$txn/GmsCore.apk")" = "$APEX_MICROG_SHA" ] || return 1

    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    printf '%s\n' "$paths" > "$APEX_COORD_DIR/paths" || return 1
    code="$(apex_code_validate "$APEX_GMS" "$paths" "$code_vault" "$APEX_COORD_DIR/bin/apex-fscrypt-policy")" || return 1
    dump="$APEX_COORD_DIR/dump.activate"
    apex_platform_dump "$APEX_GMS" "$dump" || return 1
    case "$(apex_worker_installer "$dump")" in none|com.android.vending) ;; *)
        echo 'FAIL: unsupported GMS installer record' >&2; return 1;; esac
    apex_stock_cache_fingerprint "$APEX_CACHE_ROOT" "$APEX_BACKING" > "$APEX_COORD_DIR/cache.expected" || return 1
    for name in com.android.vending com.google.android.gsf; do
        apex_platform_dump "$name" "$APEX_COORD_DIR/dump.$name" &&
            apex_platform_identity_lines "$APEX_COORD_DIR/dump.$name" > "$APEX_COORD_DIR/identity.$name" || return 1
    done
    {
        printf 'schema=1\nfingerprint=%s\nuid=%s\n' "$APEX_FINGERPRINT" "$APEX_GMS_UID"
        printf 'code=%s\ncode_vault=%s\nce_vault=%s\nde_vault=%s\ntxn=%s\nbackup=%s\n' \
            "$code" "$code_vault" "$ce_vault" "$de_vault" "$txn" "$backup"
        printf 'version=%s\n' "$(apex_worker_active_field "$dump" versionCode)"
        printf 'installer=%s\n' "$(apex_worker_installer "$dump")"
        printf 'stock_sig=%s\n' "$(apex_worker_signature "$dump")"
        printf 'accounts=%s\n' "$(apex_platform_accounts)"
        printf 'id_boot=%s\n' "$(apex_artifact_boot_id)"
        printf 'stock_apk_id=%s\nstock_apk_sha=%s\n' "$(apex_txn_id "$APEX_GMS_TARGET")" "$(apex_pkg_hash "$APEX_GMS_TARGET")"
        printf 'stock_xml_id=%s\nxml_sha=%s\n' "$(apex_txn_id "$APEX_XML_TARGET")" "$(apex_pkg_hash "$txn/permissions.xml")"
        printf 'stage_dev=%s\n' "$(apex_platform_devno "$txn/GmsCore.apk")"
        for name in apex-fscrypt-policy apex-rename-noreplace apex-remount-ro; do
            printf 'sha_%s=%s\n' "$name" "$(apex_pkg_hash "$APEX_COORD_DIR/bin/$name")"
        done
    } > "$APEX_COORD_DIR/context" || return 1
    sync
    # Every context value must be present and single-line before launching.
    for name in code version installer stock_sig accounts id_boot stock_apk_id stock_apk_sha \
            stock_xml_id xml_sha stage_dev; do
        apex_ctx "$name" >/dev/null || { echo "FAIL: context $name" >&2; return 1; }
    done
    APEX_COORD_DIR="$APEX_COORD_DIR" apex_platform_load || { echo 'FAIL: context validation' >&2; return 1; }
    [ "$(apex_ctx uid)" = "$(apex_worker_active_field "$dump" appId)" ] &&
        ! grep -q '^[[:space:]]*sharedUser=' "$dump" || { echo 'FAIL: GMS appId or shared UID' >&2; return 1; }
}

# A transaction that never left NEW (preflight refused) holds only staging:
# empty vaults, unmounted payload copies and no journals. Anything else is
# recovery evidence and is never discarded.
apex_worker_discard_unstarted()
{
    local v
    apex_worker_require_scope || return 1
    apex_data_private "$APEX_COORD_DIR" && apex_platform_load || return 1
    APEX_LOCK_TRIES=1 apex_worker_lock || return 1
    apex_worker_discard_locked
    local rc=$?
    apex_worker_unlock
    return "$rc"
}

apex_worker_discard_locked()
{
    local v
    [ "$(apex_coord_state)" = NEW ] || return 1
    for v in "$APEX_CODE_VAULT" "$APEX_CE_VAULT" "$APEX_DE_VAULT"; do
        apex_data_private "$v" && [ -z "$(ls -A "$v")" ] || return 1
    done
    [ "$(ls -A "$APEX_TXN" | LC_ALL=C sort | tr '\n' ' ')" = 'GmsCore.apk permissions.xml ' ] || return 1
    [ "$(apex_platform_init_rows)" = 0 ] || return 1
    APEX_STAGED="$APEX_DE_VAULT $APEX_CE_VAULT $APEX_CODE_VAULT $APEX_TXN $APEX_COORD_DIR"
    apex_worker_unstage
    apex_data_absent "$APEX_COORD_DIR"
}

# First value of a field in the active (non-hidden) GMS block.
apex_worker_active_field()
{
    awk -v key="$2" '
        /^Hidden system packages:/ { exit }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { active=1; next }
        active && $0 ~ ("^[[:space:]]*" key "=") {
            v=$0; sub("^[[:space:]]*" key "=", "", v); split(v, a, " "); print a[1]; exit
        }' "$1"
}

apex_worker_installer()
{
    local v
    v="$(apex_worker_active_field "$1" installerPackageName)"
    case "$v" in ''|null) printf 'none\n';; com.android.vending) printf '%s\n' "$v";; *) printf 'unsupported\n';; esac
}

apex_worker_signature()
{
    awk '
        /^Hidden system packages:/ { exit }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { active=1; next }
        active && /^[[:space:]]*signatures=/ {
            if (match($0, /signatures:\[[0-9a-f, ]+\]/)) { v=substr($0, RSTART+12, RLENGTH-13); gsub(/ /, "", v); print v }
            exit
        }' "$1"
}

apex_worker_main()
{
    local cmd="${1:-}" self="$0"
    APEX_WORKER="${APEX_WORKER:-$APEX_COORD_DIR/worker.sh}"
    export APEX_COORD_DIR APEX_WORKER
    case "$cmd" in
        status) apex_worker_status;;
        recover) apex_worker_launch recover "$self";;
        restore) apex_worker_launch restore "$self";;
        activate)
            [ "$#" = 5 ] && [ "$2" = "$APEX_ACTIVATE_TOKEN" ] || {
                echo "usage: activate $APEX_ACTIVATE_TOKEN <apk-backup-dir> <payload-dir> <helper-dir>" >&2; return 2; }
            apex_worker_activate "$3" "$4" "$5" "$self";;
        discard-unstarted) apex_worker_discard_unstarted;;
        _supervise) apex_worker_supervise "$2";;
        _watchdog) apex_worker_watchdog;;
        _init-bind) apex_platform_entered_ok && apex_platform_load && apex_platform_bind_here;;
        _init-undo) apex_platform_load && apex_platform_undo_here init;;
        _ns-undo) apex_platform_load && apex_platform_undo_here other;;
        _ns-rows) apex_platform_rows_here;;
        _hash)
            apex_platform_entered_ok || return 1
            case "$2" in "$APEX_GMS_TARGET"|"$APEX_XML_TARGET") apex_pkg_hash "$2";; *) return 2;; esac;;
        *) echo 'usage: status|recover|restore' >&2; return 2;;
    esac
}

[ "${APEX_WORKER_SOURCE_ONLY:-0}" = 1 ] || { apex_worker_main "$@"; exit $?; }
