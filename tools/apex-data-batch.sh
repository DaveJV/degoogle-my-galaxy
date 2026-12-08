# Batch orchestration for stock-data relocation. The production backend
# deliberately does not invoke this yet. The caller must supply a verified
# quiescence/stock-identity check, exclusive lock, and trusted native helpers.
# No restart, package database edit, deletion, or mount happens here.
# Experimental scope: GMS and Play Store only. GSF remains unchanged.

apex_batch_preflight()
{
    local policy="$1" rename="$2" ce="$3" de="$4" journal="$5" guard="$6"
    local gms="$7" store="$8" cls pkg owner vault src parent p_src p_dst
    [ -x "$policy" ] && [ -x "$rename" ] || return 1
    apex_data_private "$journal" || return 1
    "$guard" || return 1
    for cls in ce de; do
        case "$cls" in ce) vault="$ce";; de) vault="$de";; esac
        parent="$(apex_data_vault_parent "$cls" 0)" || return 1
        case "$vault" in "$parent"/degoogle-apex.*) ;; *) return 1;; esac
        [ "${vault%/*}" = "$parent" ] && apex_data_private "$vault" || return 1
        apex_data_absent "$vault/com.google.android.gsf" && apex_data_absent "$journal/$cls.com.google.android.gsf" || return 1
        for pkg in com.google.android.gms com.android.vending; do
            case "$pkg" in
                com.google.android.gms) owner="$gms";;
                com.android.vending) owner="$store";;
            esac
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
        apex_data_absent "$vault/com.google.android.gsf" && apex_data_absent "$journal/$cls.com.google.android.gsf" || return 1
        for pkg in com.android.vending com.google.android.gms; do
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
    local gms="$7" store="$8" cls pkg owner vault
    apex_batch_preflight "$@" || return 1
    for cls in ce de; do
        case "$cls" in ce) vault="$ce";; de) vault="$de";; esac
        for pkg in com.google.android.gms com.android.vending; do
            case "$pkg" in
                com.google.android.gms) owner="$gms";;
                com.android.vending) owner="$store";;
            esac
            "$guard" || return 2
            if ! apex_data_move "$cls" "$pkg" "$owner" "$policy" "$rename" "$vault" "$journal"; then
                apex_batch_return "$policy" "$rename" "$ce" "$de" "$journal" "$guard" && return 1
                return 2
            fi
        done
    done
    "$guard" || return 2
}
