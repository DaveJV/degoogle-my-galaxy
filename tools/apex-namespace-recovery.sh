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
