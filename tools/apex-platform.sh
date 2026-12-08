# Concrete root-worker adapters for apex-coordinator.sh.
# Exact scope: SM-S928W S928WVLU6EZIF, owner 0, GMS appId 10270, GMS only.
# Store and GSF are never moved, stopped individually, reinstalled or masked.
# Every adapter returns nonzero unless its postcondition was observed.
# No global registry/cache clearing, no lazy unmount, no recursive deletion.

APEX_FINGERPRINT=samsung/e3qcsx/e3q:17/CP2A.260605.016/S928WVLU6EZIF:user/release-keys
APEX_GMS=com.google.android.gms
APEX_GMS_UID=10270
APEX_GMS_TARGET=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000/PrebuiltGmsCoreVic.apk
APEX_GMS_CODEPATH=/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000
APEX_XML_TARGET=/apex/com.google.android.gmssystem/etc/permissions/privapp_allowlist_com.google.android.gmssystem.xml
APEX_XML_STOCK_SHA=fb9c9978ca9c77ced6c89025ceb3c50aad559edde3e3072a4f2b6e16971ee322
APEX_BACKING=/product/apex/com.google.android.gmssystem.prodvic.apex
APEX_CACHE_ROOT=/data/system/package_cache
APEX_MICROG_SHA=1094fa60ace2367ac52bd08d1bd4f33fa8144ba930e355121b28234b8ebbf382
APEX_MICROG_VERSION=252432036
APEX_RENAME_SHA=8777dfef24933ee3dda2df1a256b352241680d61145b8a63d7739fe0b688dd2e
APEX_REVIEWED_PERMS='INSTALL_LOCATION_PROVIDER NETWORK_SCAN WATCH_APPOPS'
APEX_IDENTITY_RE='^[[:space:]]*(codePath=|versionCode=|versionName=|userId=|appId=|signatures=|pkgFlags=|privateFlags=)'

apex_sleep() { sleep "$1"; }

# Context values are written once by the activation command and never sourced.
apex_ctx()
{
    local key="$1" file="$APEX_COORD_DIR/context" v
    [ -f "$file" ] && [ ! -L "$file" ] || return 1
    v="$(sed -n "s/^$key=//p" "$file")" || return 1
    [ -n "$v" ] && [ "$(printf '%s\n' "$v" | wc -l | tr -d ' ')" = 1 ] || return 1
    printf '%s\n' "$v"
}

apex_platform_epoch()
{
    local f="$APEX_COORD_DIR/epoch"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    cat "$f"
}

apex_platform_same_boot()
{
    local e
    e="$(apex_platform_epoch)" || return 1
    [ -n "$e" ] && [ "$(apex_artifact_boot_id)" = "$e" ]
}

# Decimal st_dev to the major:minor shown in mountinfo. 32-bit arithmetic
# only (mksh); larger encodings are rejected rather than misdecoded.
apex_platform_devno()
{
    local d
    d="$(stat -c %d "$1")" || return 1
    case "$d" in ''|*[!0-9]*) return 1;; esac
    [ "${#d}" -le 9 ] || return 1
    printf '%d:%d\n' $(( (d >> 8) & 4095 )) $(( (d & 255) | ((d >> 12) & 1048320) ))
}

# Load and revalidate the activation context. Helper copies are private and
# hash-pinned at activation; a changed helper blocks every mutation.
apex_platform_load()
{
    local name sha
    apex_data_private "$APEX_COORD_DIR" || return 1
    [ "$(apex_ctx schema)" = 1 ] && [ "$(apex_ctx fingerprint)" = "$APEX_FINGERPRINT" ] || return 1
    [ "$(apex_ctx uid)" = "$APEX_GMS_UID" ] || return 1
    APEX_UID="$APEX_GMS_UID"
    APEX_CODE="$(apex_ctx code)" && APEX_CODE_VAULT="$(apex_ctx code_vault)" &&
        APEX_CE_VAULT="$(apex_ctx ce_vault)" && APEX_DE_VAULT="$(apex_ctx de_vault)" &&
        APEX_TXN="$(apex_ctx txn)" && APEX_BACKUP="$(apex_ctx backup)" || return 1
    [ -f "$APEX_COORD_DIR/paths" ] && [ ! -L "$APEX_COORD_DIR/paths" ] || return 1
    APEX_PATHS="$(cat "$APEX_COORD_DIR/paths")" || return 1
    APEX_POLICY="$APEX_COORD_DIR/bin/apex-fscrypt-policy"
    APEX_RENAME="$APEX_COORD_DIR/bin/apex-rename-noreplace"
    APEX_REMOUNT="$APEX_COORD_DIR/bin/apex-remount-ro"
    apex_data_private "$APEX_COORD_DIR/bin" || return 1
    for name in apex-fscrypt-policy apex-rename-noreplace apex-remount-ro; do
        sha="$(apex_ctx "sha_$name")" || return 1
        [ -f "$APEX_COORD_DIR/bin/$name" ] && [ ! -L "$APEX_COORD_DIR/bin/$name" ] || return 1
        [ "$(apex_pkg_hash "$APEX_COORD_DIR/bin/$name")" = "$sha" ] || return 1
    done
    [ "$(apex_ctx sha_apex-rename-noreplace)" = "$APEX_RENAME_SHA" ] || return 1
    case "$APEX_TXN" in /data/adb/degoogle-txn.*) ;; *) return 1;; esac
    [ "${APEX_TXN%/*}" = /data/adb ] && apex_data_private "$APEX_TXN" || return 1
    export APEX_UID APEX_CODE APEX_CODE_VAULT APEX_CE_VAULT APEX_DE_VAULT APEX_TXN \
        APEX_BACKUP APEX_PATHS APEX_POLICY APEX_RENAME APEX_REMOUNT
}

# ---------------------------------------------------------------- lifecycle

apex_platform_server_pid()
{
    local p
    p="$(pidof system_server 2>/dev/null)" || return 1
    case "$p" in ''|*[!0-9]*) return 1;; esac
    printf '%s\n' "$p"
}

# Any process of the GMS UID, or any process holding GMS code/data open,
# means package writers are not quiescent.
apex_platform_gms_busy()
{
    local proc="${APEX_PROC:-/proc}" p u l code="${APEX_CODE:-/nonexistent}"
    for p in "$proc"/[0-9]*; do
        [ -d "$p" ] || continue
        u="$(sed -n 's/^Uid:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$p/status" 2>/dev/null)" || u=
        [ "$u" != "$APEX_GMS_UID" ] || return 0
        for l in "$p"/cwd "$p"/fd/*; do
            l="$(readlink "$l" 2>/dev/null)" || continue
            case "$l" in
                /data/user/0/$APEX_GMS|/data/user/0/$APEX_GMS/*|\
                /data/user_de/0/$APEX_GMS|/data/user_de/0/$APEX_GMS/*|\
                "$code"|"$code"/*) return 0;;
            esac
        done
    done
    return 1
}

apex_platform_stopped()
{
    [ "$(getprop init.svc.zygote)" = stopped ] && ! apex_platform_server_pid >/dev/null &&
        ! apex_platform_gms_busy
}

apex_platform_guard()
{
    apex_platform_same_boot && apex_platform_stopped
}

apex_platform_quiesce()
{
    local n=0 limit="${APEX_STOP_TIMEOUT:-60}"
    apex_platform_same_boot || return 1
    if ! apex_platform_stopped; then
        stop || return 1
    fi
    while ! apex_platform_stopped; do
        n=$((n+1)); [ "$n" -le "$limit" ] || return 1
        apex_sleep 1
    done
    sync && apex_platform_same_boot
}

# Idempotent: an already running, stable framework satisfies the postcondition.
# Otherwise start once and require one system_server PID for the settle window.
apex_platform_start()
{
    local n=0 pid="" now stable=0 limit="${APEX_START_TIMEOUT:-240}" settle="${APEX_SETTLE:-45}"
    apex_platform_same_boot || return 1
    date +'%m-%d %H:%M:%S.000' > "$APEX_COORD_DIR/start.time" || return 1
    if [ "$(getprop init.svc.zygote)" != running ]; then
        if [ "${1:-}" = stock ]; then
            apex_platform_stopped && apex_platform_all_clear && apex_platform_stopped || return 1
        fi
        start || return 1
    fi
    while [ "$n" -le "$limit" ]; do
        now="$(apex_platform_server_pid)" || now=""
        if [ -n "$now" ] && [ "$now" = "$pid" ] && [ "$(getprop init.svc.zygote)" = running ] &&
            timeout 10 pm path "$APEX_GMS" >/dev/null 2>&1; then
            stable=$((stable+1))
            if [ "$stable" -ge "$settle" ]; then
                printf '%s\n' "$now" > "$APEX_COORD_DIR/server.pid" || return 1
                apex_platform_same_boot
                return $?
            fi
        else
            # A different PID after one was seen means system_server died.
            [ -z "$pid" ] || [ -z "$now" ] || [ "$now" = "$pid" ] || return 1
            stable=0
        fi
        [ -z "$now" ] || pid="$now"
        n=$((n+1))
        apex_sleep 1
    done
    return 1
}

# ---------------------------------------------------------------- mounts

# Bind and seal both payloads in init's namespace. The framework is stopped,
# so a fresh zygote inherits the binds; /apex is private, nothing propagates.
apex_platform_bind_here()
{
    local dev
    [ "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)" ] || return 1
    APEX_TXN_DIR="$APEX_TXN"; APEX_TXN_BOOT="$(apex_platform_epoch)" || return 1
    export APEX_TXN_DIR APEX_TXN_BOOT
    dev="$(apex_ctx stage_dev)" || return 1
    [ "$(apex_txn_id "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_id)" ] &&
        [ "$(apex_txn_id "$APEX_XML_TARGET")" = "$(apex_ctx stock_xml_id)" ] || return 1
    apex_txn_bind "$APEX_TXN/GmsCore.apk" "$APEX_GMS_TARGET" "$dev" \
        "/adb/${APEX_TXN##*/}/GmsCore.apk" "$APEX_REMOUNT" || return 1
    apex_txn_bind "$APEX_TXN/permissions.xml" "$APEX_XML_TARGET" "$dev" \
        "/adb/${APEX_TXN##*/}/permissions.xml" "$APEX_REMOUNT" || return 1
    [ "$(apex_pkg_hash "$APEX_GMS_TARGET")" = "$APEX_MICROG_SHA" ] &&
        [ "$(apex_pkg_hash "$APEX_XML_TARGET")" = "$(apex_ctx xml_sha)" ]
}

# Undo inside one namespace. Init's namespace is journaled; other namespaces
# use the read-only ownership check. Mount identities (st_dev) are only
# comparable within the activation boot: after a full reboot every bind is
# gone, so a row is a failure and stock content is checked by hash in init.
apex_platform_undo_here()
{
    local kind="$1" dev root key target source stock row same=1
    apex_platform_entered_ok || return 1
    dev="$(apex_ctx stage_dev)" || return 1
    [ "$(apex_artifact_boot_id)" = "$(apex_ctx id_boot)" ] || same=0
    for key in permissions gms; do
        case "$key" in
            gms) target="$APEX_GMS_TARGET"; source="$APEX_TXN/GmsCore.apk"; stock="$(apex_ctx stock_apk_id)";;
            permissions) target="$APEX_XML_TARGET"; source="$APEX_TXN/permissions.xml"; stock="$(apex_ctx stock_xml_id)";;
        esac
        [ -n "$stock" ] || return 1
        root="/adb/${APEX_TXN##*/}/${source##*/}"
        row="$(apex_txn_row "$target")" || return 1
        if [ "$same" = 0 ]; then
            [ -z "$row" ] || return 1
        elif [ "$kind" = init ] && [ -n "$row" ]; then
            APEX_TXN_DIR="$APEX_TXN"; APEX_TXN_BOOT="$(apex_platform_epoch)" || return 1
            export APEX_TXN_DIR APEX_TXN_BOOT
            apex_txn_undo "$source" "$target" "$dev" "$root" "$stock" || return 1
        elif [ "$kind" != init ] && [ -z "$row" ] && [ ! -e "$target" ] && [ ! -L "$target" ]; then
            # Bootstrap-style views without this APEX hold nothing to undo.
            continue
        else
            apex_ns_undo_one "$source" "$target" "$dev" "$root" "$stock" || return 1
        fi
    done
}

# Every subcommand run through nsenter first proves it is in the namespace
# the inventory named; a reused PID or descriptor fails closed.
apex_platform_entered_ok()
{
    [ -n "${APEX_EXPECT_NS:-}" ] && [ "$(readlink /proc/self/ns/mnt)" = "$APEX_EXPECT_NS" ]
}

# Rows for either target in this namespace, then any nsfs mount-namespace
# pins visible here ("pin mnt:[id]").
apex_platform_rows_here()
{
    apex_platform_entered_ok || return 1
    awk -v a="$APEX_GMS_TARGET" -v b="$APEX_XML_TARGET" '
        $5==a || $5==b {n++}
        { for (i=7;i<=NF && $i!="-";i++); if ($(i+1)=="nsfs" && $4 ~ /^mnt:\[[0-9]+\]$/) pins[$4]=1 }
        END { print n+0; for (p in pins) print "pin " p }' "${APEX_TXN_MOUNTINFO:-/proc/self/mountinfo}"
}

# Run a worker subcommand inside the namespace referenced by an nsenter path.
apex_platform_in_ns()
{
    local entry="$1" ns="$2"; shift 2
    APEX_EXPECT_NS="$ns" nsenter --mount="$entry" -- sh "$APEX_WORKER" "$@"
}

apex_platform_in_init()
{
    local ns
    ns="$(readlink /proc/1/ns/mnt)" || return 1
    apex_platform_in_ns /proc/1/ns/mnt "$ns" "$@"
}

apex_platform_init_rows()
{
    local out
    out="$(apex_platform_in_init _ns-rows)" || return 1
    printf '%s\n' "$out" | head -n 1
}

# Complete sweep: every reachable namespace has zero rows and every nsfs pin
# seen from inside any of them is itself in the inventory.
apex_platform_all_clear()
{
    local inv ns entry out pin
    inv="$(apex_ns_inventory)" || return 1
    while IFS=' ' read -r ns entry; do
        [ -n "$ns" ] || continue
        out="$(apex_platform_in_ns "$entry" "$ns" _ns-rows)" || return 1
        [ "$(printf '%s\n' "$out" | head -n 1)" = 0 ] || return 1
        for pin in $(printf '%s\n' "$out" | sed -n 's/^pin //p'); do
            printf '%s\n' "$inv" | grep -Fq "$pin " || return 1
        done
    done <<EOF
$inv
EOF
}

# Namespace-aware removal. Non-init namespaces first, init last, then a fresh
# complete sweep must show zero rows everywhere.
apex_platform_unbind()
{
    local inv init ns entry round=0
    apex_platform_guard || return 1
    init="$(readlink /proc/1/ns/mnt)" || return 1
    while [ "$round" -lt 2 ]; do
        round=$((round+1))
        inv="$(apex_ns_inventory)" || return 1
        while IFS=' ' read -r ns entry; do
            [ -n "$ns" ] && [ "$ns" != "$init" ] || continue
            apex_platform_in_ns "$entry" "$ns" _ns-undo || return 1
        done <<EOF
$inv
EOF
        apex_platform_in_init _init-undo || return 1
    done
    apex_platform_guard && apex_platform_all_clear
}

apex_platform_bind()
{
    apex_platform_guard || return 1
    apex_platform_in_init _init-bind || return 1
    apex_platform_guard
}

# Start stock Android. If the framework is stopped, a complete sweep must
# first prove no bind survives anywhere.
apex_platform_start_stock()
{
    apex_platform_start stock
}

# ---------------------------------------------------------------- cache

# While any bind row exists the stock GMS parser-cache entry must be the exact
# pre-activation bytes. A non-stock entry is moved aside (never deleted) only
# with the framework stopped and a complete sweep showing no binds; absence
# is safe because the next scan reparses the genuine stock APK.
apex_platform_cache()
{
    local expected file current
    expected="$(cat "$APEX_COORD_DIR/cache.expected")" || return 1
    if apex_stock_cache_verify "$APEX_CACHE_ROOT" "$APEX_BACKING" "$expected"; then
        return 0
    fi
    apex_platform_guard && apex_platform_all_clear || return 1
    current="$(apex_cache_plan "$APEX_CACHE_ROOT")" || return 1
    current="$(printf '%s\n' "$current" | grep '/PrebuiltGmsCoreVic@362204000-' || true)"
    [ -n "$current" ] || return 0
    [ "$(printf '%s\n' "$current" | wc -l | tr -d ' ')" = 1 ] || return 1
    file="$APEX_CODE_VAULT/cache.$(date +%s).${current##*/}"
    apex_data_absent "$file" || return 1
    printf 'CACHE_ASIDE %s %s\n' "$current" "$file" >> "$APEX_COORD_DIR/events" || return 1
    sync && "$APEX_RENAME" "$current" "$file" && sync || return 1
    apex_data_absent "$current"
}

# ---------------------------------------------------------------- verification

apex_platform_dump()
{
    local pkg="$1" out="$2"
    timeout 30 dumpsys package "$pkg" > "$out" || return 1
    grep -Fq "Package [$pkg]" "$out"
}

# Active (non-hidden) GMS block of a dumpsys file running the microG payload.
apex_platform_microg_identity()
{
    local file="$1" stock_sig="$2"
    awk -v uid="$APEX_GMS_UID" -v ver="$APEX_MICROG_VERSION" -v code="$APEX_GMS_CODEPATH" \
        -v sig="$stock_sig" -v perms="$APEX_REVIEWED_PERMS" '
        BEGIN { np=split(perms, want, " ") }
        /^Hidden system packages:/ { hidden=1; active=0 }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { if (!hidden) {active=1; n++} else active=0 }
        !active { next }
        /^[[:space:]]*appId=/ { v=$0; sub(/^[[:space:]]*appId=/,"",v); if (v==uid) id++; else bad=1 }
        /^[[:space:]]*sharedUser=/ { bad=1 }
        /^[[:space:]]*codePath=/ { v=$0; sub(/^[[:space:]]*codePath=/,"",v); if (v==code) cp++; else bad=1 }
        /^[[:space:]]*versionCode=/ { v=$0; sub(/^[[:space:]]*versionCode=/,"",v); split(v,a," "); if (a[1]==ver) vc++; else bad=1 }
        /^[[:space:]]*apexModuleName=com[.]google[.]android[.]gmssystem$/ { am++ }
        /^[[:space:]]*pkgFlags=/ { if ($0 ~ /UPDATED_SYSTEM_APP/) bad=1 }
        /^[[:space:]]*privateFlags=/ { if ($0 ~ /(^|[[:space:]])PRIVILEGED([[:space:]]|]|$)/) priv++ }
        /^[[:space:]]*signatures=/ { if (sig != "" && index($0, sig)) bad=1; s++ }
        {
            for (i=1;i<=np;i++)
                if ($0 ~ ("^[[:space:]]*android[.]permission[.]" want[i] ": granted=true")) got[want[i]]=1
        }
        END {
            for (i=1;i<=np;i++) if (!got[want[i]]) bad=1
            exit !(n==1 && id==1 && cp==1 && vc==1 && am>=1 && priv>=1 && s>=1 && !bad)
        }' "$file"
}

# Factory stock after unbind: APEX code path, no update, exact stock APK.
apex_platform_factory_identity()
{
    awk -v uid="$APEX_GMS_UID" -v code="$APEX_GMS_CODEPATH" '
        /^Hidden system packages:/ { hidden=1; active=0 }
        /^[[:space:]]*Package \[com[.]google[.]android[.]gms\] / { if (!hidden) {active=1; n++} else active=0 }
        !active { next }
        /^[[:space:]]*appId=/ { v=$0; sub(/^[[:space:]]*appId=/,"",v); if (v==uid) id++; else bad=1 }
        /^[[:space:]]*sharedUser=/ { bad=1 }
        /^[[:space:]]*codePath=/ { v=$0; sub(/^[[:space:]]*codePath=/,"",v); if (v==code) cp++; else bad=1 }
        /^[[:space:]]*pkgFlags=/ { if ($0 ~ /UPDATED_SYSTEM_APP/) bad=1 }
        END { exit !(n==1 && id==1 && cp==1 && !bad) }' "$1"
}

apex_platform_log_check()
{
    local log="$1"
    grep -Eq 'Expected better com[.]google[.]android[.]gms' "$log" &&
        grep -Eq 'com[.]google[.]android[.]gms.*signature changed; retaining data' "$log" || return 1
    ! grep -Eq 'Ignoring unexpected fallback path|Failed to parse original system package|not in privileged permission allowlist' "$log" &&
        ! grep -E 'no longer exists|Deleting invalid package|Destroying' "$log" | grep -Fq "$APEX_GMS"
}

# Stable identity lines. PackageSignatures{<identityHashCode> ...} changes on
# every system_server start and must not be compared across restarts.
apex_platform_identity_lines()
{
    grep -E "$APEX_IDENTITY_RE" "$1" | sed 's/PackageSignatures{[0-9a-f]* /PackageSignatures{ /'
}

apex_platform_accounts_ok()
{
    local now
    now="$(apex_platform_accounts)" || {
        printf 'ACCOUNTS_UNREADABLE\n' >> "$APEX_COORD_DIR/events"; return 1; }
    [ "$now" = "$(apex_ctx accounts)" ] && return 0
    printf 'ACCOUNTS_CHANGED expected=%s observed=%s\n' "$(apex_ctx accounts)" "$now" >> "$APEX_COORD_DIR/events"
    return 1
}

# "<count>:<sha256>" of the sorted Google account (name,type) entries from a
# complete, successful owner-only dump. Only the hash is stored.
apex_platform_accounts()
{
    local f="$APEX_COORD_DIR/.accounts" list n
    if ! timeout 30 dumpsys account > "$f" 2>/dev/null; then rm -f "$f"; return 1; fi
    # dumpsys reports a service timeout in its output and still exits 0.
    if grep -Eq 'DUMP TIMEOUT|Can.t find service' "$f"; then rm -f "$f"; return 1; fi
    [ "$(grep -c '^User UserInfo{' "$f")" = 1 ] && grep -q '^User UserInfo{0:' "$f" || { rm -f "$f"; return 1; }
    # Exactly the declared number of account rows must follow the owner's
    # "Accounts: N" header; a truncated dump fails instead of matching.
    list="$(awk '
        /^User UserInfo\{0:/ { user=1; next }
        user && !seen && /^[[:space:]]+Accounts: [0-9]+$/ { want=$2+0; seen=1; if (want==0) done=1; next }
        seen && !done {
            if ($0 !~ /^[[:space:]]+Account \{name=.*, type=[^}]*\}$/) { bad=1; exit }
            n++; if ($0 ~ /, type=com[.]google\}$/) { sub(/^[[:space:]]+/, ""); print }
            if (n==want) done=1
        }
        END { exit !(seen && done && !bad) }' "$f")" || { rm -f "$f"; return 1; }
    list="$(printf '%s\n' "$list" | sed '/^$/d' | LC_ALL=C sort -u)"
    rm -f "$f"
    if [ -z "$list" ]; then n=0; else n="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"; fi
    printf '%s:%s\n' "$n" "$(printf '%s\n' "$list" | sha256sum | cut -d' ' -f1)"
}

# Store and GSF must keep their exact code/signature identity.
apex_platform_others_unchanged()
{
    local pkg tmp
    tmp="$APEX_COORD_DIR/.others"
    for pkg in com.android.vending com.google.android.gsf; do
        apex_platform_dump "$pkg" "$tmp" || return 1
        apex_platform_identity_lines "$tmp" > "$tmp.id" || return 1
        cmp -s "$tmp.id" "$APEX_COORD_DIR/identity.$pkg" || return 1
    done
    rm -f "$tmp" "$tmp.id"
}

apex_platform_verify_microg()
{
    local d="$APEX_COORD_DIR"
    apex_platform_same_boot || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.microg" || return 1
    apex_platform_microg_identity "$d/dump.microg" "$(apex_ctx stock_sig)" || return 1
    [ "$(apex_platform_in_init _hash "$APEX_GMS_TARGET")" = "$APEX_MICROG_SHA" ] || return 1
    timeout 30 logcat -d -b all -t "$(cat "$d/start.time")" > "$d/log.microg" 2>/dev/null || return 1
    apex_platform_log_check "$d/log.microg" || return 1
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# No bind in init and both APEX targets expose the exact stock bytes.
apex_platform_stock_targets_ok()
{
    [ "$(apex_platform_init_rows)" = 0 ] &&
        [ "$(apex_platform_in_init _hash "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_sha)" ] &&
        [ "$(apex_platform_in_init _hash "$APEX_XML_TARGET")" = "$APEX_XML_STOCK_SHA" ]
}

apex_platform_verify_factory()
{
    local d="$APEX_COORD_DIR" raw paths
    apex_platform_stock_targets_ok || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.factory" || return 1
    apex_platform_factory_identity "$d/dump.factory" && return 0
    # The verified stock update is also acceptable (nothing was moved).
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    apex_stock_update_identity "$d/dump.factory" "$APEX_GMS_UID" "$(apex_ctx version)" &&
        apex_stock_update_verify_files "$APEX_BACKUP/$APEX_GMS" "$paths"
}

apex_platform_verify_stock()
{
    local d="$APEX_COORD_DIR" raw paths
    apex_platform_stock_targets_ok || return 1
    apex_platform_dump "$APEX_GMS" "$d/dump.stock" || return 1
    apex_stock_update_identity "$d/dump.stock" "$APEX_GMS_UID" "$(apex_ctx version)" || return 1
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    apex_stock_update_verify_files "$APEX_BACKUP/$APEX_GMS" "$paths" || return 1
    apex_platform_others_unchanged
}

# Restore the saved update through PackageInstaller sessions, streamed from
# the root-private, hash-verified copies. Never move the old code directory.
apex_platform_reinstall()
{
    local apks out sid f installer size
    if apex_platform_verify_stock; then return 0; fi
    apks="$(apex_stock_update_paths "$APEX_BACKUP")" || return 1
    installer="$(apex_ctx installer)" || return 1
    case "$installer" in
        none) out="$(timeout 60 pm install-create -r --user 0)" || return 1;;
        com.android.vending) out="$(timeout 60 pm install-create -r --user 0 -i "$installer")" || return 1;;
        *) return 1;;
    esac
    sid="$(printf '%s\n' "$out" | sed -n 's/^Success: created install session \[\([0-9][0-9]*\)\]$/\1/p')"
    [ -n "$sid" ] || return 1
    printf 'INSTALL_SESSION %s\n' "$sid" >> "$APEX_COORD_DIR/events"
    for f in $apks; do
        size="$(stat -c %s "$f")" || { pm install-abandon "$sid" >/dev/null 2>&1; return 1; }
        if ! timeout 300 pm install-write -S "$size" "$sid" "${f##*/}" - < "$f" >/dev/null; then
            pm install-abandon "$sid" >/dev/null 2>&1; return 1
        fi
    done
    out="$(timeout 300 pm install-commit "$sid")" || return 1
    printf '%s\n' "$out" | grep -qx 'Success' || return 1
    apex_platform_verify_stock
}

# The returned directories are the exact stock inodes with the stock owner.
apex_platform_verify_return()
{
    local cls src file vault
    for cls in ce de; do
        src="$(apex_data_plan_path "$cls" 0 "$APEX_GMS")" || return 1
        file="$APEX_COORD_DIR/$cls.$APEX_GMS"
        if apex_data_absent "$file"; then
            # Never moved: the live directory is still the stock one.
            case "$cls" in ce) vault="$APEX_CE_VAULT";; de) vault="$APEX_DE_VAULT";; esac
            apex_data_absent "$vault/$APEX_GMS" && [ -d "$src" ] || return 1
            continue
        fi
        [ -f "$file" ] && [ ! -L "$file" ] || return 1
        [ "$(sed -n 's/^state=//p' "$file")" = RETURNED ] || return 1
        [ "$(apex_data_identity "$src")" = "$(sed -n 's/^identity=//p' "$file")" ] || return 1
        case "$(stat -c '%u:%g' "$src")" in "$APEX_GMS_UID:$APEX_GMS_UID") ;; *) return 1;; esac
    done
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# ---------------------------------------------------------------- preflight

# Revalidate everything that can change between staging and quiescence.
apex_platform_preflight()
{
    local raw paths users
    [ "$(id -u)" = 0 ] && [ "$(getenforce)" = Enforcing ] || return 1
    [ "$(getprop ro.build.fingerprint)" = "$APEX_FINGERPRINT" ] || return 1
    apex_platform_same_boot || return 1
    users="$(timeout 20 pm list users)" || return 1
    [ "$(printf '%s\n' "$users" | grep -c 'UserInfo{')" = 1 ] &&
        printf '%s\n' "$users" | grep -q 'UserInfo{0:' || return 1
    [ "$(settings get global airplane_mode_on)" = 1 ] || return 1
    apex_pkg_verify_snapshot "$APEX_GMS" "$APEX_BACKUP" || return 1
    raw="$(timeout 20 pm path "$APEX_GMS")" || return 1
    paths="$(apex_pkg_paths "$APEX_GMS" "$raw")" || return 1
    [ "$paths" = "$APEX_PATHS" ] || return 1
    [ "$(apex_code_validate "$APEX_GMS" "$paths" "$APEX_CODE_VAULT" "$APEX_POLICY")" = "$APEX_CODE" ] || return 1
    apex_platform_dump "$APEX_GMS" "$APEX_COORD_DIR/dump.preflight" || return 1
    apex_stock_update_identity "$APEX_COORD_DIR/dump.preflight" "$APEX_GMS_UID" "$(apex_ctx version)" || return 1
    apex_stock_cache_verify "$APEX_CACHE_ROOT" "$APEX_BACKING" "$(cat "$APEX_COORD_DIR/cache.expected")" || return 1
    # The APEX package directory must hold exactly one APK (no splits).
    [ "$(cd "$APEX_GMS_CODEPATH" && ls -d -- *.apk)" = PrebuiltGmsCoreVic.apk ] || return 1
    [ "$(apex_txn_id "$APEX_GMS_TARGET")" = "$(apex_ctx stock_apk_id)" ] &&
        [ "$(apex_txn_id "$APEX_XML_TARGET")" = "$(apex_ctx stock_xml_id)" ] || return 1
    [ "$(apex_pkg_hash "$APEX_TXN/GmsCore.apk")" = "$APEX_MICROG_SHA" ] &&
        [ "$(apex_pkg_hash "$APEX_TXN/permissions.xml")" = "$(apex_ctx xml_sha)" ] || return 1
    [ "$(apex_platform_init_rows)" = 0 ] || return 1
    apex_platform_accounts_ok || return 1
    apex_platform_others_unchanged
}

# Candidate APEX allowlist = exact stock bytes plus the three reviewed lines,
# each once, inside the GMS block. Anything else is rejected.
apex_platform_xml_candidate_ok()
{
    local candidate="$1" stock_sha="$2" re p
    re='^[[:space:]]*<permission name="android[.]permission[.](INSTALL_LOCATION_PROVIDER|NETWORK_SCAN|WATCH_APPOPS)"/>[[:space:]]*$'
    [ "$(grep -Ec "$re" "$candidate")" = 3 ] || return 1
    for p in $APEX_REVIEWED_PERMS; do
        [ "$(grep -c "\"android[.]permission[.]$p\"" "$candidate")" = 1 ] || return 1
    done
    [ "$(grep -Ev "$re" "$candidate" | sha256sum | cut -d' ' -f1)" = "$stock_sha" ] || return 1
    awk -v re="$re" '
        /<privapp-permissions[[:space:]]+package="com[.]google[.]android[.]gms"/ { inblk=1 }
        $0 ~ re { if (inblk) ok++; else bad=1 }
        /<\/privapp-permissions>/ { inblk=0 }
        END { exit !(ok==3 && !bad) }' "$candidate"
}
