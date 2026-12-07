/* AArch64 Linux: atomic, non-overwriting rename. No copy fallback. */
typedef unsigned long u64;
__attribute__((used,noinline)) int run(u64 *stack) {
    if (stack[0] != 3) return 2;
    register long x8 __asm__("x8") = 276; /* renameat2 */
    register long x0 __asm__("x0") = -100; /* AT_FDCWD */
    register long x1 __asm__("x1") = stack[2];
    register long x2 __asm__("x2") = -100;
    register long x3 __asm__("x3") = stack[3];
    register long x4 __asm__("x4") = 1; /* RENAME_NOREPLACE */
    __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8),"r"(x1),"r"(x2),"r"(x3),"r"(x4) : "memory");
    return x0 == 0 ? 0 : 3;
}
__asm__(".global _start\n_start:\n mov x0, sp\n bl run\n mov x8, #93\n svc #0\n");
