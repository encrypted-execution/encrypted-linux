#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/syscall.h>
static double now(void){ struct timespec ts; clock_gettime(CLOCK_MONOTONIC,&ts);
  return ts.tv_sec+ts.tv_nsec/1e9; }
int main(int argc,char**argv){
  long n = argc>1?atol(argv[1]):10000000L;
  double t0,t1;
  volatile long acc=0;
  t0=now();
  for(long i=0;i<n;i++) acc+=syscall(SYS_getpid);
  t1=now();
  printf("BENCH getpid n=%ld sec=%.4f ns_per=%.1f acc=%ld\n",n,t1-t0,(t1-t0)*1e9/n,acc);
  int fd=open("/dev/null",O_WRONLY);
  if(fd<0){ printf("BENCH no devnull\n"); return 1; }
  t0=now();
  for(long i=0;i<n;i++) acc+=write(fd,"x",1);
  t1=now();
  printf("BENCH write n=%ld sec=%.4f ns_per=%.1f acc=%ld\n",n,t1-t0,(t1-t0)*1e9/n,acc);
  /* macro: busybox workload via system() */
  t0=now();
  int rc=system("i=0; while [ $i -lt 200 ]; do ls /bin >/dev/null; echo hello | grep -q hello; i=$((i+1)); done");
  t1=now();
  printf("BENCH macro sec=%.4f rc=%d\n",t1-t0,rc);
  return 0;
}
