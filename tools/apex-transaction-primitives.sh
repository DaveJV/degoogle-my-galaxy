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
