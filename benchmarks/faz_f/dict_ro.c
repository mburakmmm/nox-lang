#include <stdio.h>
#include <time.h>
#include <stdint.h>
int main(){int64_t d[1024];for(int k=0;k<1024;k++)d[k]=k*3+1;struct timespec a,b;clock_gettime(CLOCK_MONOTONIC,&a);int64_t acc=0;for(int64_t i=0;i<20000000;i++){acc=(acc+d[(i*31+1)&1023])&0x3FFFFFFF;}clock_gettime(CLOCK_MONOTONIC,&b);printf("BENCH\tdict_ro_global\t%f\t%lld\nBENCH\tdict_ro_local\t%f\t%lld\n",(b.tv_sec-a.tv_sec)*1e3+(b.tv_nsec-a.tv_nsec)/1e6,acc,(b.tv_sec-a.tv_sec)*1e3+(b.tv_nsec-a.tv_nsec)/1e6,acc);}
