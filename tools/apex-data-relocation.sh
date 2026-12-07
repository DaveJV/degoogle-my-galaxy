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
