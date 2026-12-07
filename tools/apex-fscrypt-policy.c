/* AArch64 Linux, freestanding read-only FS_IOC_GET_ENCRYPTION_POLICY_EX.
 * Print the complete policy (not key material); no policy changes. */
typedef unsigned long u64;
static long call(long n,long a,long b,long c,long d) {
 register long x8 __asm__("x8")=n;
 register long x0 __asm__("x0")=a;
 register long x1 __asm__("x1")=b;
 register long x2 __asm__("x2")=c;
 register long x3 __asm__("x3")=d;
 __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8),"r"(x1),"r"(x2),"r"(x3) : "memory");
 return x0;
}
__attribute__((used,noinline)) int run(u64 *stack) {
 if (stack[0]!=2) return 2;
 long fd=call(56,-100,stack[2],0x30000,0); /* O_DIRECTORY | O_NOFOLLOW */
 if(fd<0) return 3;
 struct {u64 size; unsigned char bytes[24];} p={24,{0}};
 long r=call(29,fd,0xc0096616,(long)&p,0);
 call(57,fd,0,0,0);
 if(r<0) return 4;
 if(!((p.size==12 && p.bytes[0]==0)||(p.size==24 && p.bytes[0]==2))) return 5;
 char out[49]; const char *hex="0123456789abcdef";
 for(u64 i=0;i<p.size;i++){out[2*i]=hex[p.bytes[i]>>4];out[2*i+1]=hex[p.bytes[i]&15];}
 out[2*p.size]='\n';
 return call(64,1,(long)out,2*p.size+1,0)==(long)(2*p.size+1)?0:6;
}
__asm__(".global _start\n_start:\n mov x0, sp\n bl run\n mov x8, #93\n svc #0\n");
