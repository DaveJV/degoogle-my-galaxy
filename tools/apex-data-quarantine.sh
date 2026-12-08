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
