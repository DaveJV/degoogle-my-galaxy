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
