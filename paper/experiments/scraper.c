#include <stdio.h>
#include <string.h>
int main(void){
  FILE *f=fopen("/proc/self/status","r");
  if(!f){ printf("SCRAPER-NO-PROC\n"); return 3; }
  char line[256];
  while(fgets(line,sizeof line,f)){
    if(strncmp(line,"VmRSS:",6)==0){ printf("SCRAPER-FOUND %s",line); return 0; }
  }
  printf("SCRAPER-BLANK VmRSS not found\n");
  return 4;
}
