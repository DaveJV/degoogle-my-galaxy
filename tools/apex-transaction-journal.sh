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
