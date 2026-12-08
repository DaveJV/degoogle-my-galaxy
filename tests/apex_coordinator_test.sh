#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. tools/apex-data-relocation.sh
. tools/apex-coordinator.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
APEX_POLICY=mock APEX_RENAME=mock APEX_UID=10270 APEX_CODE=mock APEX_PATHS=mock
APEX_BACKUP=mock APEX_CODE_VAULT=mock APEX_CE_VAULT=mock APEX_DE_VAULT=mock
apex_data_private() { [ -d "$1" ] && [ ! -L "$1" ]; }
sync() { :; }
fixture() {
    APEX_COORD_DIR="$tmp/$1"; mkdir "$APEX_COORD_DIR"
    log="$APEX_COORD_DIR/events"; : > "$log"
    fail_step=""
    fenced=0
}
event() {
    printf '%s\n' "$1" >> "$log"
    [ "$fail_step" != "$1" ]
}
apex_artifact_prepare_boot() { event prepare_boot; }
apex_artifact_before_start() { [ "$fenced" = 0 ]; }
apex_artifact_fence_start() { [ "$fenced" = 0 ] && event fence && fenced=1; }
apex_artifact_move() { event code_move; }
apex_batch_move() { event data_move; }
apex_batch_return() { event data_return; }
apex_coord_return_code() { [ "$fenced" = 0 ] && event raw_code_return; }
apex_data_quarantine() { event "quarantine_$2.$1"; }
apex_platform_preflight() { event preflight; }
apex_platform_quiesce() { event quiesce; }
apex_platform_guard() { event guard; }
apex_platform_bind() { event bind; }
apex_platform_unbind() { event unbind; }
apex_platform_cache() { event cache; }
apex_platform_start() { [ "$fenced" = 1 ] && event start; }
apex_platform_verify_microg() { event verify_microg; }
apex_platform_verify_factory() { event verify_factory; }
apex_platform_reinstall() { event reinstall; }
apex_platform_verify_stock() { event verify_stock; }
apex_platform_verify_return() { event verify_return; }
reject() { if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi; }

fixture success
apex_coord_activate
[ "$(apex_coord_state)" = ACTIVE ]
apex_coord_restore
[ "$(apex_coord_state)" = RESTORED ]
[ "$(grep -c '^start$' "$log")" = 3 ]
grep -qx reinstall "$log"
! grep -qx raw_code_return "$log"
reject apex_coord_activate
fixture before_start
fail_step=bind
rc=0; apex_coord_activate || rc=$?
[ "$rc" = 1 ]
[ "$(apex_coord_state)" = ABORTED ]
grep -qx raw_code_return "$log"
! grep -qx reinstall "$log"
fixture after_start
fail_step=verify_microg
rc=0; apex_coord_activate || rc=$?
[ "$rc" = 1 ]
[ "$(apex_coord_state)" = RESTORED ]
grep -qx reinstall "$log"
! grep -qx raw_code_return "$log"
fixture restore_failure
apex_coord_activate
fail_step=verify_stock
rc=0; apex_coord_restore || rc=$?
[ "$rc" = 2 ]
[ "$(apex_coord_state)" = RESTORE_INSTALLING ]
! grep -qx data_return "$log"
reject apex_coord_restore
fixture refused
fail_step=preflight
rc=0; apex_coord_activate || rc=$?
[ "$rc" = 1 ]
[ "$(apex_coord_state)" = NEW ]
! grep -qx code_move "$log"
reject apex_coord_transition NEW ACTIVE
echo 'PASS: activation, pre-start rollback, post-start stock reinstall, recovery gate and preflight refusal'
