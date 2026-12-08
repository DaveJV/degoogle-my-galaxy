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
        RESTORE_DATA_RETURNING:RESTORE_FINAL_START|RESTORE_FINAL_START:RESTORED) ;;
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

# This path is valid only before any possible package scan. Never use it
# once the durable start fence exists, even if start itself reported failure.
apex_coord_abort()
{
    local phase
    phase="$(apex_coord_state)" || return 2
    if [ "$phase" != ABORTING ]; then
        apex_coord_transition "$phase" ABORTING || return 2
    fi
    apex_platform_quiesce && apex_platform_guard || return 2
    apex_artifact_before_start "$APEX_CODE_VAULT" || return 2
    apex_platform_unbind || return 2
    apex_coord_return_data || return 2
    apex_coord_return_code || return 2
    apex_platform_cache || return 2
    apex_artifact_fence_start "$APEX_CODE_VAULT" || return 2
    apex_platform_start && apex_platform_verify_stock && apex_platform_verify_return || return 2
    apex_coord_transition ABORTING ABORTED || return 2
    return 1
}

apex_coord_activate()
{
    [ "$(apex_coord_state)" = NEW ] || return 2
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

apex_coord_quarantine()
{
    local slot="$1" cls vault
    for cls in ce de; do
        case "$cls" in ce) vault="$APEX_CE_VAULT";; de) vault="$APEX_DE_VAULT";; esac
        apex_data_quarantine "$cls" "$slot" "$APEX_UID" "$APEX_POLICY" "$APEX_RENAME" \
            "$vault" "$APEX_COORD_DIR" apex_platform_guard || return 1
    done
}

# Once start has been attempted, the only supported code recovery is stock
# factory scan followed by normal PackageInstaller restoration. Never invoke
# raw update-code return on this branch. The intent journal is retained on
# every failure; retry must first reconcile the physical state of that phase.
apex_coord_restore()
{
    local phase
    phase="$(apex_coord_state)" || return 2
    case "$phase" in STARTING|ACTIVE) ;; *) return 2;; esac
    apex_coord_transition "$phase" RESTORE_QUIESCING || return 2
    apex_platform_quiesce && apex_platform_guard || return 2
    apex_coord_transition RESTORE_QUIESCING RESTORE_UNBINDING || return 2
    apex_platform_unbind && apex_platform_cache && apex_coord_quarantine microg || return 2
    apex_coord_transition RESTORE_UNBINDING RESTORE_FACTORY_START || return 2
    apex_platform_start && apex_platform_verify_factory || return 2
    apex_coord_transition RESTORE_FACTORY_START RESTORE_INSTALLING || return 2
    apex_platform_reinstall && apex_platform_verify_stock || return 2
    apex_coord_transition RESTORE_INSTALLING RESTORE_STOCK_VERIFIED || return 2
    apex_coord_transition RESTORE_STOCK_VERIFIED RESTORE_DATA_QUIESCING || return 2
    apex_platform_quiesce && apex_platform_guard || return 2
    apex_coord_transition RESTORE_DATA_QUIESCING RESTORE_DATA_RETURNING || return 2
    apex_coord_quarantine stock && apex_coord_return_data || return 2
    apex_coord_transition RESTORE_DATA_RETURNING RESTORE_FINAL_START || return 2
    apex_platform_start && apex_platform_verify_stock && apex_platform_verify_return || return 2
    apex_coord_transition RESTORE_FINAL_START RESTORED || return 2
}
