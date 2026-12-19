/* Stock LD_PRELOAD shim: override printf, emit via canonical write syscall.
   -nostdlib, no libc dependency, so loader differences don't mask binding. */
static long sys3(long n,long a,long b,long c){
  long r; __asm__ volatile("syscall":"=a"(r):"a"(n),"D"(a),"S"(b),"d"(c):"rcx","r11","memory");
  return r;
}
int printf(const char *fmt, ...){
  (void)fmt;
  const char msg[]="PRELOAD-OK\n";
  sys3(1,1,(long)msg,sizeof(msg)-1); /* canonical __NR_write=1 */
  return 11;
}
