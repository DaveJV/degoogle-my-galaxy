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
