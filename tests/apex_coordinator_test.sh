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
cur_boot=11111111-1111-1111-1111-111111111111
apex_artifact_boot_id() { printf '%s\n' "$cur_boot"; }
fixture() {
    cur_boot=11111111-1111-1111-1111-111111111111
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
journal_data() {
    for c in ce de; do
        printf 'schema=1\nstate=%s\nsource=x\nvault=y\nidentity=z\n' "$1" > "$APEX_COORD_DIR/$c.com.google.android.gms"
    done
}
apex_batch_move() { event data_move && journal_data PRESERVED; }
apex_batch_return() { event data_return && journal_data RETURNED; }
apex_coord_return_code() { [ "$fenced" = 0 ] && event raw_code_return; }
apex_data_quarantine() { event "quarantine_$2.$1"; }
apex_platform_preflight() { event preflight; }
apex_platform_quiesce() { event quiesce; }
apex_platform_guard() { event guard; }
apex_platform_bind() { event bind; }
apex_platform_unbind() { event unbind; }
apex_platform_cache() { event cache; }
apex_platform_start() { { [ "$fenced" = 1 ] || [ "$cur_boot" != 11111111-1111-1111-1111-111111111111 ]; } && event start; }
apex_platform_start_stock() { apex_platform_start; }
apex_data_plan_path() { printf '%s/live-%s\n' "$tmp" "$1"; }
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
# Same-boot resume after a fixed failure continues at the journaled phase.
fail_step=""
apex_coord_restore
[ "$(apex_coord_state)" = RESTORED ]
[ "$(grep -c '^quarantine_microg' "$log")" = 2 ]
grep -qx data_return "$log"

fixture refused
fail_step=preflight
rc=0; apex_coord_activate || rc=$?
[ "$rc" = 1 ]
[ "$(apex_coord_state)" = NEW ]
! grep -qx code_move "$log"
reject apex_coord_transition NEW ACTIVE

# ACTIVE is a resting state; recover alone never restores it.
fixture resting
apex_coord_activate
: > "$log"
apex_coord_recover
[ "$(apex_coord_state)" = ACTIVE ] && [ ! -s "$log" ]

# Full reboot while microG active: binds gone, temporary root regained later.
fixture reboot_active
apex_coord_activate
cur_boot=22222222-2222-2222-2222-222222222222
: > "$log"
apex_coord_recover
[ "$(apex_coord_state)" = RESTORED ]
[ "$(cat "$APEX_COORD_DIR/rebooted-from")" = ACTIVE ]
[ "$(cat "$APEX_COORD_DIR/epoch")" = "$cur_boot" ]
grep -qx reinstall "$log" && grep -qx unbind "$log"
grep -qx quarantine_microg.ce "$log" && grep -qx quarantine_stock.de "$log"
! grep -qx raw_code_return "$log"

# Reboot before any move: verify stock and close without restart cycles.
fixture reboot_unmoved
fail_step=code_move
saved_moved="$(declare -f apex_coord_moved)"
apex_coord_moved() { return 1; }
printf 'QUIESCED\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
cur_boot=33333333-3333-3333-3333-333333333333
: > "$log"
apex_coord_recover
[ "$(apex_coord_state)" = ABORTED ]
[ "$(cat "$log")" = verify_stock ]
eval "$saved_moved"

# Reboot after data preservation but before start: post-scan path only.
fixture reboot_preserved
printf 'PRESERVED\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch; journal_data PRESERVED
mkdir -p "$tmp/vault"; APEX_CODE_VAULT="$tmp/vault"
cur_boot=44444444-4444-4444-4444-444444444444
apex_coord_recover
[ "$(apex_coord_state)" = RESTORED ]
grep -qx reinstall "$log" && ! grep -qx raw_code_return "$log"
APEX_CODE_VAULT=mock

# Reboot during data return resumes there, never re-quarantines as microG.
fixture reboot_returning
printf 'RESTORE_DATA_RETURNING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch; journal_data PRESERVED
cur_boot=55555555-5555-5555-5555-555555555555
apex_coord_recover
[ "$(apex_coord_state)" = RESTORED ]
! grep -q '^quarantine_microg' "$log" && grep -qx quarantine_stock.ce "$log"
! grep -qx reinstall "$log"

# Reboot during reinstall resumes at the factory scan check.
fixture reboot_installing
printf 'RESTORE_INSTALLING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch; journal_data PRESERVED
cur_boot=66666666-6666-6666-6666-666666666666
apex_coord_recover
[ "$(apex_coord_state)" = RESTORED ]
[ "$(head -1 "$log")" = start ] && ! grep -q '^quarantine_microg' "$log"

# Partially returned data: returned class is never quarantined again.
fixture partial_return; fenced=1
printf 'RESTORE_DATA_RETURNING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch; journal_data PRESERVED
printf 'schema=1\nstate=RETURNED\nsource=x\nvault=y\nidentity=z\n' > "$APEX_COORD_DIR/de.com.google.android.gms"
apex_coord_restore
! grep -qx quarantine_stock.de "$log" && grep -qx quarantine_stock.ce "$log"

# PREPARED holds no mutation; recovery closes it without stopping Android.
fixture prepared
printf 'PREPARED\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
apex_coord_recover
[ "$(apex_coord_state)" = ABORTED ] && [ ! -s "$log" ]

# Same-boot interruption between moves aborts through the pre-start path.
fixture interrupted
printf 'PRESERVING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
rc=0; apex_coord_recover || rc=$?
[ "$rc" = 0 ] && [ "$(apex_coord_state)" = ABORTED ] && grep -qx raw_code_return "$log"

# Interruption after the abort fence resumes with start and checks only.
fixture abort_fenced; fenced=1
printf 'ABORT_STARTING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
rc=0; apex_coord_recover || rc=$?
[ "$rc" = 0 ] && [ "$(apex_coord_state)" = ABORTED ]
[ "$(cat "$log")" = "$(printf 'start\nverify_stock\nverify_return')" ]
# Interruption between ABORT_STARTING and the fence writes the fence first.
fixture abort_unfenced
printf 'ABORT_STARTING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
apex_coord_recover
[ "$(head -1 "$log")" = fence ] && ! grep -qx raw_code_return "$log"
# A failed abort start leaves ABORT_STARTING for a later retry.
fixture abort_retry; fenced=1; fail_step=verify_stock
printf 'ABORT_STARTING\n' > "$APEX_COORD_DIR/phase"; apex_coord_set_epoch
rc=0; apex_coord_recover || rc=$?
[ "$rc" = 2 ] && [ "$(apex_coord_state)" = ABORT_STARTING ]

# Settling uses the original inode alone: a replacement recreated at the
# live path after a reboot never hides where the original is.
fixture settle
live="$tmp/settle-live"; APEX_CE_VAULT="$tmp/settle-ce"; APEX_DE_VAULT="$tmp/settle-de"
mkdir -p "$live" "$APEX_CE_VAULT/com.google.android.gms" "$APEX_DE_VAULT"
apex_data_plan_path() { printf '%s/%s\n' "$live" "$1"; }
mkdir "$live/ce"
id_vault="$(apex_data_identity "$APEX_CE_VAULT/com.google.android.gms")"
printf 'schema=1\nstate=MOVE_INTENT\nsource=%s\nvault=%s\nidentity=%s\n' "$live/ce" "$APEX_CE_VAULT/com.google.android.gms" "$id_vault" > "$APEX_COORD_DIR/ce.com.google.android.gms"
apex_coord_settle
[ "$(sed -n 's/^state=//p' "$APEX_COORD_DIR/ce.com.google.android.gms")" = PRESERVED ]
printf 'schema=1\nstate=MOVE_INTENT\nsource=%s\nvault=%s\nidentity=%s\n' "$live/ce" "$APEX_CE_VAULT/com.google.android.gms" "0:0:0:0:0" > "$APEX_COORD_DIR/ce.com.google.android.gms"
reject apex_coord_settle

# A recreated replacement after an earlier quarantine goes to a new slot.
fixture overflow
mkdir -p "$live/ce"
printf 'schema=1\nstate=PRESERVED\nsource=x\nvault=y\nidentity=z\n' > "$APEX_COORD_DIR/ce.com.google.android.gms.stock"
apex_coord_quarantine_class ce stock "$APEX_CE_VAULT"
grep -qx quarantine_stock.1.ce "$log"
printf 'schema=1\nstate=PRESERVED\nsource=x\nvault=y\nidentity=z\n' > "$APEX_COORD_DIR/ce.com.google.android.gms.stock.1"
: > "$log"; apex_coord_quarantine_class ce stock "$APEX_CE_VAULT"
grep -qx quarantine_stock.2.ce "$log"
rmdir "$live/ce"; : > "$log"; apex_coord_quarantine_class ce stock "$APEX_CE_VAULT"
grep -qx quarantine_stock.ce "$log"
# A quarantine rename interrupted before PRESERVED (and a live directory
# recreated after reboot) is settled from the slot inode, then the new
# replacement goes to the next slot.
fixture slot_settle
mkdir -p "$live/ce" "$APEX_CE_VAULT/com.google.android.gms.stock"
sid="$(apex_data_identity "$APEX_CE_VAULT/com.google.android.gms.stock")"
printf 'schema=1\nstate=MOVE_INTENT\nsource=%s\nvault=%s\nidentity=%s\n' "$live/ce" "$APEX_CE_VAULT/com.google.android.gms.stock" "$sid" > "$APEX_COORD_DIR/ce.com.google.android.gms.stock"
apex_coord_quarantine_class ce stock "$APEX_CE_VAULT"
[ "$(sed -n 's/^state=//p' "$APEX_COORD_DIR/ce.com.google.android.gms.stock")" = PRESERVED ]
grep -qx quarantine_stock.1.ce "$log"
APEX_CE_VAULT=mock; APEX_DE_VAULT=mock

fixture illegal
reject apex_coord_transition NEW REBOOTED
printf 'RESTORED\n' > "$APEX_COORD_DIR/phase"
reject apex_coord_transition RESTORED REBOOTED
echo 'PASS: activation, pre-start rollback, post-start stock reinstall, resume, reboot reconciliation, fenced abort resume, inode settling, quarantine slots, recovery gate and preflight refusal'
