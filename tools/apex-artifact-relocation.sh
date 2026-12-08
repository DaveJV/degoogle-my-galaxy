# Move only the verified GMS update-code directory.
# Caller holds the operation lock, has stopped all writers, and supplies a
# trusted guard. Return is for pre-scan rollback only: after framework start
# the stock update must be reinstalled through PackageManager. No production entrypoint here.

apex_artifact_identity()
{
    [ ! -L "$1" ] && { [ -f "$1" ] || [ -d "$1" ]; } || return 1
    stat -c '%d:%i:%u:%g:%a:%C' "$1"
}
apex_artifact_location()
{
    local src="$1" dst="$2" identity="$3"
    [ -n "$identity" ] || return 1
    if [ "$(apex_artifact_identity "$src")" = "$identity" ] && apex_data_absent "$dst"; then
        printf 'SOURCE\n'
    elif apex_data_absent "$src" && [ "$(apex_artifact_identity "$dst")" = "$identity" ]; then
        printf 'VAULT\n'
    else
        return 1
    fi
}
apex_artifact_vault()
{
    local vault="$1"
    case "$vault" in /data/adb/degoogle-code.*) ;; *) return 1;; esac
    [ "${vault%/*}" = /data/adb ] && apex_data_private "$vault" &&
        [ "$(realpath "$vault")" = "$vault" ]
}
apex_artifact_key()
{
    local kind="$1" src="$2" pkg="$3"
    case "$kind" in
        code)
            [ "$pkg" = com.google.android.gms ] || return 1
            [ "$(apex_code_dir "$pkg" "$src/base.apk")" = "$src" ] || return 1
            printf 'code.%s\n' "$pkg";;
        *) return 1;;
    esac
}
apex_artifact_write()
{
    local file="$1" state="$2" src="$3" dst="$4" identity="$5" tmp
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    apex_data_private "${file%/*}" && [ ! -L "$file" ] || return 1
    tmp="$(mktemp "${file%/*}/.record.XXXXXX")" || return 1
    (umask 077; printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' \
        "$state" "$src" "$dst" "$identity" > "$tmp") || return 1
    sync && mv -f "$tmp" "$file" && sync
}
apex_artifact_move()
{
    local kind="$1" src="$2" pkg="$3" vault="$4" policy="$5" rename="$6" guard="$7" paths="$8"
    local key dst file identity p1 p2
    apex_artifact_vault "$vault" && [ -x "$policy" ] && [ -x "$rename" ] || return 1
    key="$(apex_artifact_key "$kind" "$src" "$pkg")" || return 1
    apex_artifact_prepare_boot "$vault" && apex_artifact_before_start "$vault" && "$guard" || return 1
    case "$kind" in
        code)
            [ "$(apex_code_validate "$pkg" "$paths" "$vault" "$policy")" = "$src" ] || return 1
            p1="$(apex_data_policy "$policy" "$src")" || return 1;;
    esac
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] && [ "$(stat -c %d "$src")" = "$(stat -c %d "$vault")" ] || return 1
    dst="$vault/$key"; file="$vault/$key.journal"
    apex_data_absent "$dst" && apex_data_absent "$file" || return 1
    identity="$(apex_artifact_identity "$src")" || return 1
    apex_artifact_write "$file" MOVE_INTENT "$src" "$dst" "$identity" || return 1
    apex_artifact_before_start "$vault" && "$guard" && [ "$(apex_artifact_location "$src" "$dst" "$identity")" = SOURCE ] || return 1
    "$rename" "$src" "$dst" || return 1
    [ "$(apex_artifact_location "$src" "$dst" "$identity")" = VAULT ] || return 1
    apex_artifact_write "$file" PRESERVED "$src" "$dst" "$identity"
}
apex_artifact_return_before_scan()
{
    local kind="$1" src="$2" pkg="$3" vault="$4" policy="$5" rename="$6" guard="$7"
    local key dst file identity state loc p1 p2
    apex_artifact_vault "$vault" && [ -x "$policy" ] && [ -x "$rename" ] || return 1
    key="$(apex_artifact_key "$kind" "$src" "$pkg")" || return 1
    dst="$vault/$key"; file="$vault/$key.journal"
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    state="$(sed -n 's/^state=//p' "$file")" || return 1
    identity="$(sed -n 's/^identity=//p' "$file")" || return 1
    case "$state" in MOVE_INTENT|PRESERVED|RETURN_INTENT|RETURNED) ;; *) return 1;; esac
    printf '%s\n' "$identity" | grep -Eq '^[0-9]+:[0-9]+:[0-9]+:[0-9]+:[0-7]+:.+$' || return 1
    [ "$(cat "$file")" = "$(printf 'schema=1\nstate=%s\nsource=%s\nvault=%s\nidentity=%s\n' "$state" "$src" "$dst" "$identity")" ] || return 1
    apex_artifact_before_start "$vault" && "$guard" || return 1
    [ "$(realpath "${src%/*}")" = "${src%/*}" ] || return 1
    p1="$(apex_data_policy "$policy" "${src%/*}")" || return 1
    p2="$(apex_data_policy "$policy" "$vault")" || return 1
    [ "$p1" = "$p2" ] || return 1
    loc="$(apex_artifact_location "$src" "$dst" "$identity")" || return 1
    case "$loc" in
        SOURCE) ;;
        VAULT)
            [ "$state" != RETURNED ] || return 1
            apex_artifact_write "$file" RETURN_INTENT "$src" "$dst" "$identity" || return 1
            apex_artifact_before_start "$vault" && "$guard" && [ "$(apex_artifact_location "$src" "$dst" "$identity")" = VAULT ] || return 1
            "$rename" "$dst" "$src" || return 1
            [ "$(apex_artifact_location "$src" "$dst" "$identity")" = SOURCE ] || return 1;;
        *) return 1;;
    esac
    apex_artifact_write "$file" RETURNED "$src" "$dst" "$identity"
}

# A durable one-way fence is set before any framework start. Any existing
# marker, even an incomplete write, prohibits raw code return.
apex_artifact_boot_id()
{
    cat /proc/sys/kernel/random/boot_id
}
apex_artifact_prepare_boot()
{
    local vault="$1" boot
    apex_artifact_vault "$vault" && apex_data_absent "$vault/framework-started" || return 1
    boot="$(apex_artifact_boot_id)" || return 1
    printf '%s\n' "$boot" | grep -Eq '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' || return 1
    if apex_data_absent "$vault/boot"; then
        # A surviving journal without boot evidence is not a fresh vault.
        apex_data_absent "$vault/code.com.google.android.gms.journal" || return 1
        (umask 077; set -C; printf '%s\n' "$boot" > "$vault/boot") || return 1
        sync || return 1
    fi
    apex_artifact_before_start "$vault"
}
apex_artifact_before_start()
{
    local vault="$1" boot
    apex_artifact_vault "$vault" && apex_data_absent "$vault/framework-started" || return 1
    [ -f "$vault/boot" ] && [ ! -L "$vault/boot" ] || return 1
    boot="$(apex_artifact_boot_id)" || return 1
    [ -n "$boot" ] && [ "$(cat "$vault/boot")" = "$boot" ]
}
apex_artifact_fence_start()
{
    local vault="$1"
    apex_artifact_before_start "$vault" || return 1
    (umask 077; set -C; printf 'STARTED\n' > "$vault/framework-started") || return 1
    sync && [ "$(cat "$vault/framework-started")" = STARTED ]
}
