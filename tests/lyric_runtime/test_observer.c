#include "observer.h"
#include <assert.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { OWNER_SIZE=PJD_LYRIC_BUFFER_OFFSET+76+4 };
static pjd_lyric_runtime runtime;
static void (*obs)(uint64_t *,int);
static unsigned counts[8];
static int expected_failure;
static jmp_buf jump;
void gate_obs_set(int id,void (*fn)(uint64_t *,int)){assert(id==17);obs=fn;}
int gate_obs_present(int id){return id==17;}
static void fail(const char *text){assert(expected_failure && text && *text);longjmp(jump,1);}
static void gate(uint64_t *r,int event,int changed1,int changed2){
 uint64_t before[31];memcpy(before,r,sizeof before);assert(event>=1&&event<=7);counts[event]++;
 obs(r,event);
 for(int i=0;i<31;i++)if(i!=changed1 && i!=changed2)assert(before[i]==r[i]);
}
static char *native(unsigned char *owner){return (char *)(owner+PJD_LYRIC_BUFFER_OFFSET);}
static void clear_event(unsigned char *owner,int event){
 uint64_t r[31]={0};uintptr_t p=(uintptr_t)native(owner);
 if(event==1){r[0]=(uintptr_t)owner;r[19]=p;}
 else if(event==5){r[0]=(uintptr_t)owner;r[11]=PJD_LYRIC_BUFFER_OFFSET;}
 else if(event==6){r[19]=(uintptr_t)owner;r[21]=p;}
 else {assert(event==7);r[8]=(uintptr_t)owner;r[9]=PJD_LYRIC_BUFFER_OFFSET;}
 gate(r,event,-1,-1);
 /* Model only the confirmed STR XZR: flags belong to the guest. */
 memset(native(owner),0,8);
}
static void copy_display(unsigned char *owner,const char *text,size_t len,int32_t index,int32_t color){
 char *buf=native(owner);unsigned char saved[76],flags[4];memcpy(saved,buf,76);memcpy(flags,buf+76,4);
 uint64_t r[31]={0};r[20]=(uintptr_t)owner;r[19]=(uintptr_t)buf;r[1]=(uintptr_t)text;r[2]=76;r[21]=(uint32_t)index;
 gate(r,2,19,2);
 char *dest=(char *)(uintptr_t)r[19];
 if(len<=75)assert(dest==buf&&r[2]==76);else assert(dest!=buf&&r[2]>=len+1);
 memcpy(dest,text,len+1); /* mock the original bounded copy, not the guest */
 if(len>75)assert(!memcmp(buf,saved,76));
 r[0]=len;gate(r,4,-1,-1);
 uint64_t d[31]={0};d[19]=(uintptr_t)owner;d[21]=(uintptr_t)buf;d[3]=(uint32_t)color;
 gate(d,3,21,-1);const char *shown=(const char *)(uintptr_t)d[21];
 assert(!memcmp(shown,text,len+1));assert(!memcmp(flags,buf+76,4));
 if(len<=75)assert(shown==buf);else assert(shown!=buf && !memcmp(buf,saved,76));
}
static void synthetic(unsigned char *a,unsigned char *b){
 char first[80],second[80];memset(first,'A',79);first[79]=0;memset(second,'B',79);second[79]=0;
 clear_event(a,1);copy_display(a,first,79,1,-1);clear_event(b,1);copy_display(b,second,79,2,2);
 for(int event=5;event<=7;event++){
  clear_event(a,event);uint64_t r[31]={0};r[19]=(uintptr_t)a;r[21]=(uintptr_t)native(a);r[3]=9;
  gate(r,3,21,-1);assert(r[21]==(uintptr_t)native(a));
  r[19]=(uintptr_t)b;r[21]=(uintptr_t)native(b);gate(r,3,21,-1);assert(!memcmp((void *)(uintptr_t)r[21],second,80));
  copy_display(a,first,79,1,-1);
 }
 clear_event(a,1);
 const char bad[]={(char)0xc0,(char)0x80,0};uint64_t r[31]={0};
 r[20]=(uintptr_t)a;r[19]=(uintptr_t)native(a);r[1]=(uintptr_t)bad;r[2]=76;
 expected_failure=1;if(!setjmp(jump)){obs(r,2);assert(!"invalid UTF-8 accepted");}expected_failure=0;
 char toolong[257];memset(toolong,'C',256);toolong[256]=0;r[1]=(uintptr_t)toolong;
 expected_failure=1;if(!setjmp(jump)){obs(r,2);assert(!"long input accepted");}expected_failure=0;
 r[1]=(uintptr_t)first;r[2]=75;
 expected_failure=1;if(!setjmp(jump)){obs(r,2);assert(!"wrong capacity accepted");}expected_failure=0;
 r[2]=76;gate(r,2,19,2);char *dest=(char *)(uintptr_t)r[19];
 memcpy(dest,first,80);r[0]=78;
 expected_failure=1;if(!setjmp(jump)){obs(r,4);assert(!"wrong length accepted");}expected_failure=0;
 uint64_t display[31]={0};display[19]=(uintptr_t)a;display[21]=(uintptr_t)native(a);
 gate(display,3,21,-1);assert(display[21]==(uintptr_t)native(a));
 uint64_t invalid_clear[31]={0};invalid_clear[0]=(uintptr_t)a;invalid_clear[11]=1;
 expected_failure=1;if(!setjmp(jump)){obs(invalid_clear,5);assert(!"wrong clear offset accepted");}expected_failure=0;
}
static int read_exact(FILE *f,void *p,size_t n){return fread(p,1,n,f)==n;}
static void replay(const char *path,unsigned char *a,unsigned char *b){
 FILE *f=fopen(path,"rb");assert(f);char magic[4];assert(read_exact(f,magic,4)&&!memcmp(magic,"LYR1",4));
 size_t charts=0,events=0,longs=0,clears=0;unsigned char *owner=a;
 for(;;){
  unsigned char kind;size_t got=fread(&kind,1,1,f);if(!got)break;
  int64_t tick;int32_t index,color;uint16_t len;
  assert(read_exact(f,&tick,8)&&read_exact(f,&index,4)&&read_exact(f,&color,4)&&read_exact(f,&len,2));
  assert(len<=255);
  if(!kind){assert(index==0&&len==0);owner=(charts++%2)?a:b;clear_event(owner,1);continue;}
  assert(kind==1&&charts);char text[256];assert(read_exact(f,text,len));text[len]=0;
  clear_event(owner,1);events++;
  if(index<0 || (index==0 && !len)){assert(len==0);clears++;uint64_t r[31]={0};r[19]=(uintptr_t)owner;r[21]=(uintptr_t)native(owner);r[3]=(uint32_t)color;
   gate(r,3,21,-1);assert(r[21]==(uintptr_t)native(owner));}
  else {copy_display(owner,text,len,index,color);if(len>75)longs++;}
  (void)tick;
 }
 fclose(f);
 printf("DSC replay charts=%zu events=%zu long=%zu clears=%zu\n",charts,events,longs,clears);
}
int main(int argc,char **argv){
 assert(argc==2);unsigned char *a=malloc(OWNER_SIZE),*b=malloc(OWNER_SIZE);assert(a&&b);
 memset(a,0x31,OWNER_SIZE);memset(b,0x42,OWNER_SIZE);
 assert(!pjd_lyric_observer_install(&runtime,fail)&&obs);synthetic(a,b);replay(argv[1],a,b);
 for(int i=1;i<=7;i++){assert(counts[i]);printf("event%d=%u ",i,counts[i]);}puts("");
 pjd_lyric_observer_close();assert(!obs);free(a);free(b);puts("PASS OBS 17 simulation");return 0;
}
