# Read-only stock application-data preservation preflight.
# No package contents, credentials, or account databases are read or exported.
# APK backups may live in /data/adb; application data must not be copied there.
# The actual snapshot/restore requires a quiescent framework, matching
# encryption policies, verified ownership/labels and a separate restore test.

apex_data_plan_path()
{
    local cls="$1" uid="$2" pkg="$3"
    case "$uid" in 0) ;; *) return 1;; esac
    case "$pkg" in
        com.google.android.gms|com.android.vending|com.google.android.gsf) ;;
        *) return 1;;
    esac
    case "$cls" in
        ce) printf '/data/user/%s/%s\n' "$uid" "$pkg";;
        de) printf '/data/user_de/%s/%s\n' "$uid" "$pkg";;
        *) return 1;;
    esac
}
apex_data_vault_parent()
{
    case "$1:$2" in
        ce:0) printf '/data/misc_ce/0\n';;
        de:0) printf '/data/misc_de/0\n';;
        *) return 1;;
    esac
}
apex_data_policy()
{
    local helper="$1" path="$2" p
    [ -x "$helper" ] && [ -d "$path" ] && [ ! -L "$path" ] || return 1
    p="$("$helper" get_policy "$path" 2>/dev/null)" || return 1
    # Only accept the machine-readable policy ID format from a verified
    # helper. Never equate missing/empty policy output with a match.
    case "$p" in ''|*[!0-9a-f]*) return 1;; esac
    case "${#p}" in 16|32) ;; *) return 1;; esac
    printf '%s\n' "$p"
}
apex_data_plan()
{
    local cls="$1" pkg="$2" owner="$3" helper="$4" src parent s d meta
    case "$owner" in ''|*[!0-9]*) return 1;; esac
    [ "$owner" -ge 10000 ] && [ "$owner" -lt 100000 ] || return 1
    src="$(apex_data_plan_path "$cls" 0 "$pkg")" || return 1
    parent="$(apex_data_vault_parent "$cls" 0)" || return 1
    [ ! -L "$src" ] || return 1
    if [ ! -e "$src" ]; then
        # Missing CE data is not proof of absence while the user is locked.
        return 1
    fi
    [ -d "$src" ] && [ -d "$parent" ] && [ ! -L "$parent" ] || return 1
    meta="$(stat -c '%u:%g:%a' "$src")" || return 1
    case "$meta" in "$owner:$owner:"*) ;; *) return 1;; esac
    s="$(apex_data_policy "$helper" "$src")" || return 1
    d="$(apex_data_policy "$helper" "$parent")" || return 1
    [ "$s" = "$d" ] || return 1
    # Matching IDs alone are not sufficient to authorize a copy. The helper
    # must eventually compare full fscrypt policy metadata, and the caller
    # must verify an actual vault directory before writing application data.
    printf '%s %s %s %s\n' "$cls" "$pkg" "$src" "$parent"
}
