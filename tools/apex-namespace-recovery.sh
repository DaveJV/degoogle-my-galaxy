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
