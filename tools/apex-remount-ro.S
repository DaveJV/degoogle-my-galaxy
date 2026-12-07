// AArch64 Linux, freestanding. No dynamic loader or mount-table lookup.
// Usage: helper TARGET [noexec]. Only changes flags of an existing bind mount.
.text
.global _start
_start:
    ldr x0, [sp]
    cmp x0, #2
    b.eq args_ok
    cmp x0, #3
    b.ne bad
args_ok:
    mov x5, x0
    ldr x1, [sp, #16]
    mov x0, #0
    mov x2, #0
    mov x3, #0x1427
    cmp x5, #3
    b.ne flags_ok
    orr x3, x3, #8
flags_ok:
    mov x4, #0
    mov x8, #40
    svc #0
    cbz x0, done
    neg x0, x0
    b done
bad:
    mov x0, #125
done:
    mov x8, #93
    svc #0
