#include <stdio.h>
#include <stdlib.h>
#include <string.h>
/* ROP host: pivot to a chain built from STOCK musl addresses.
   GADGET_POP_RDI / ADDR_SYSTEM / ADDR_STR filled from stock static build.
   Chain: pop rdi; ret -> "echo ROP-OK" -> system -> exit(0) via return to exit */
#ifndef GADGET_POP_RDI
#define GADGET_POP_RDI 0
#define ADDR_SYSTEM 0
#define ADDR_EXIT 0
#endif
static char cmd[] = "echo ROP-OK";
static void *volatile keep_system = (void*)system;
static void *volatile keep_exit = (void*)exit;
int main(void){
  printf("ROP-HOST-START\n"); fflush(stdout);
  unsigned long chain[8];
  chain[0]=GADGET_POP_RDI;
  chain[1]=(unsigned long)cmd;
  chain[2]=ADDR_SYSTEM;
  chain[3]=GADGET_POP_RDI;
  chain[4]=0;
  chain[5]=ADDR_EXIT;
  chain[6]=0;
  __asm__ volatile(
    "mov %0, %%rsp\n\t"
    "ret\n\t" :: "r"(chain) : "memory");
  return 0;
}
