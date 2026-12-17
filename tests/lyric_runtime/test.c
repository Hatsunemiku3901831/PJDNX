#include "lyrics.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { char bytes[76]; unsigned char flag[4]; } guest_object;
static pjd_lyric_runtime runtime;
static guest_object a,b;
static void apply(guest_object *o,const char *src,size_t length) {
 char before[76];unsigned char flags[4];memcpy(before,o->bytes,76);memcpy(flags,o->flag,4);
 char *dest=NULL;size_t cap=0;uintptr_t id=(uintptr_t)o;
 int mode=pjd_lyric_prepare(&runtime,id,o->bytes,src,length,&dest,&cap);
 assert(mode==PJD_LYRIC_SHORT || mode==PJD_LYRIC_LONG);
 assert(!memcmp(flags,o->flag,4));
 if(mode==PJD_LYRIC_LONG){
  assert(dest!=o->bytes && cap>length && !pjd_lyric_display(&runtime,id,o->bytes));
  memcpy(dest,src,length+1);
  assert(!pjd_lyric_publish(&runtime,id,dest,length));
  assert(!memcmp(before,o->bytes,76) && !memcmp(flags,o->flag,4));
  const char *text=pjd_lyric_display(&runtime,id,o->bytes);
  assert(text && !memcmp(text,src,length+1));
 }else {
  assert(dest==o->bytes && cap==76 && !pjd_lyric_display(&runtime,id,o->bytes));
  memcpy(dest,src,length+1);
  assert(!memcmp(flags,o->flag,4));
 }
}
static void synth(void) {
 memset(&a,0x33,sizeof a);memset(&b,0x44,sizeof b);
 char s75[76],s76[77],s255[256],s256[257];
 memset(s75,'x',75);s75[75]=0;
 memset(s76,'y',76);s76[76]=0;
 memset(s255,'z',255);s255[255]=0;
 memset(s256,'z',256);s256[256]=0;
 apply(&a,s75,75);apply(&a,s76,76);apply(&b,s255,255);
 assert(!memcmp(pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes),s76,77));
 assert(!memcmp(pjd_lyric_display(&runtime,(uintptr_t)&b,b.bytes),s255,256));
 pjd_lyric_clear(&runtime,(uintptr_t)&a);
 assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
 assert(pjd_lyric_display(&runtime,(uintptr_t)&b,b.bytes));
 apply(&a,s76,76);apply(&a,"short",5);assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
 apply(&a,s76,76);pjd_lyric_release(&runtime,(uintptr_t)&a);
 assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
 char *dest=NULL;size_t capacity=0;
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,s256,256,&dest,&capacity)==PJD_LYRIC_ERROR);
 const char bad1[]={ (char)0xc0,(char)0x80,0 };
 const char bad2[]={ (char)0xed,(char)0xa0,(char)0x80,0 };
 const char bad3[]={ (char)0xf4,(char)0x90,(char)0x80,(char)0x80,0 };
 const char bad4[]={ 'x',0,'y',0 };
 const char bad5[]={ 'x','y',0 };
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad1,2,&dest,&capacity)==PJD_LYRIC_ERROR);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad2,3,&dest,&capacity)==PJD_LYRIC_ERROR);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad3,4,&dest,&capacity)==PJD_LYRIC_ERROR);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad4,3,&dest,&capacity)==PJD_LYRIC_ERROR);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad5,1,&dest,&capacity)==PJD_LYRIC_ERROR);
 char boundary[79];memset(boundary,'a',74);boundary[74]=(char)0xe3;boundary[75]=(char)0x81;boundary[76]=(char)0x82;boundary[77]=0;
 apply(&a,boundary,77);assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,b.bytes));
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,s76,76,&dest,&capacity)==PJD_LYRIC_LONG);
 memcpy(dest,s76,40);assert(pjd_lyric_publish(&runtime,(uintptr_t)&a,dest,76)==PJD_LYRIC_ERROR);
 assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
 pjd_lyric_clear(&runtime,(uintptr_t)&a);pjd_lyric_clear(&runtime,(uintptr_t)&b);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,s76,76,&dest,&capacity)==PJD_LYRIC_LONG);
 memcpy(dest,s76,77);
 assert(pjd_lyric_publish(&runtime,(uintptr_t)&a,a.bytes,76)==PJD_LYRIC_ERROR);
 assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
 guest_object many[PJD_LYRIC_OBJECTS+1];memset(many,0x22,sizeof many);
 for(int i=0;i<PJD_LYRIC_OBJECTS;i++)apply(&many[i],s76,76);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&many[PJD_LYRIC_OBJECTS],many[PJD_LYRIC_OBJECTS].bytes,s76,76,&dest,&capacity)==PJD_LYRIC_ERROR);
 pjd_lyric_clear(&runtime,(uintptr_t)&many[0]);
 apply(&many[PJD_LYRIC_OBJECTS],s76,76);
 for(int i=1;i<=PJD_LYRIC_OBJECTS;i++)pjd_lyric_release(&runtime,(uintptr_t)&many[i]);
 apply(&a,s76,76);
 assert(pjd_lyric_prepare(&runtime,(uintptr_t)&a,a.bytes,bad1,2,&dest,&capacity)==PJD_LYRIC_ERROR);
 assert(!pjd_lyric_display(&runtime,(uintptr_t)&a,a.bytes));
}
static void real_input(const char *path){
 FILE *f=fopen(path,"rb");assert(f);size_t rows=0,longs=0,max=0;
 for(;;){
  unsigned char hdr[2];size_t n=fread(hdr,1,2,f);if(!n)break;assert(n==2);
  size_t length=(size_t)hdr[0]|((size_t)hdr[1]<<8);assert(length<=255);
  char text[256];assert(fread(text,1,length,f)==length);text[length]=0;
  guest_object *o=(rows%2)?&a:&b;apply(o,text,length);
  if(length>75)longs++;
  if(length>max)max=length;
  if(rows%3==0)pjd_lyric_clear(&runtime,(uintptr_t)o);
  rows++;
 }
 fclose(f);printf("private replay rows=%zu long=%zu max_bytes=%zu\n",rows,longs,max);
}
int main(int argc,char **argv){assert(argc==2);synth();real_input(argv[1]);puts("PASS synthetic and private replay");return 0;}
