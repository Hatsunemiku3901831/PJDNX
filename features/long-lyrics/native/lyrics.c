#include "lyrics.h"
#include <string.h>

/* RFC 3629 scalar values, no embedded NUL. */
static int valid_utf8(const unsigned char *s,size_t n) {
    size_t i=0;
    while(i<n) {
        unsigned c=s[i++],v,need,min;
        if(c==0)return 0;
        if(c<0x80)continue;
        if(c>=0xc2 && c<=0xdf){need=1;v=c&31;min=0x80;}
        else if(c>=0xe0 && c<=0xef){need=2;v=c&15;min=0x800;}
        else if(c>=0xf0 && c<=0xf4){need=3;v=c&7;min=0x10000;}
        else return 0;
        if(need>n-i)return 0;
        while(need--){unsigned d=s[i++];if((d&0xc0)!=0x80)return 0;v=(v<<6)|(d&63);}
        if(v<min || v>0x10ffff || (v>=0xd800 && v<=0xdfff))return 0;
    }
    return 1;
}
static pjd_lyric_object *find(pjd_lyric_runtime *r,uintptr_t owner) {
    for(size_t i=0;i<PJD_LYRIC_OBJECTS;i++)
        if(r->objects[i].occupied && r->objects[i].owner==owner)return &r->objects[i];
    return NULL;
}
void pjd_lyric_clear(pjd_lyric_runtime *r,uintptr_t owner) {
    pjd_lyric_object *o=find(r,owner);
    if(o)memset(o,0,sizeof *o);
}
void pjd_lyric_release(pjd_lyric_runtime *r,uintptr_t owner) {
    pjd_lyric_object *o=find(r,owner);
    if(o)memset(o,0,sizeof *o);
}
int pjd_lyric_prepare(pjd_lyric_runtime *r,uintptr_t owner,const char *native,
                      const char *src,size_t length,char **destination,size_t *capacity) {
    if(!r || !owner || !native || !src || !destination || !capacity)return PJD_LYRIC_ERROR;
    pjd_lyric_object *o=find(r,owner);
    if(o && o->native!=native){pjd_lyric_release(r,owner);o=NULL;}
    if(length>PJD_LYRIC_MAX_BYTES || src[length]!=0 || !valid_utf8((const unsigned char*)src,length)) {
        if(o)pjd_lyric_clear(r,owner);
        return PJD_LYRIC_ERROR;
    }
    if(length<PJD_LYRIC_NATIVE_BYTES) {
        if(o)pjd_lyric_clear(r,owner);
        *destination=(char*)native;*capacity=PJD_LYRIC_NATIVE_BYTES;
        return PJD_LYRIC_SHORT;
    }
    if(!o) {
        for(size_t i=0;i<PJD_LYRIC_OBJECTS;i++)if(!r->objects[i].occupied){o=&r->objects[i];break;}
        if(!o)return PJD_LYRIC_ERROR;
        memset(o,0,sizeof *o);o->owner=owner;o->native=native;o->occupied=1;
    }
    o->visible=0;o->pending=1;o->length=length;
    memcpy(o->expected,src,length+1);
    memset(o->staging,0xa5,sizeof o->staging);
    *destination=o->staging;*capacity=sizeof o->staging;
    return PJD_LYRIC_LONG;
}
int pjd_lyric_publish(pjd_lyric_runtime *r,uintptr_t owner,const char *destination,size_t length) {
    pjd_lyric_object *o=find(r,owner);
    if(!o || !o->pending || destination!=o->staging || length!=o->length ||
       memcmp(o->staging,o->expected,o->length+1)) {
        if(o)pjd_lyric_clear(r,owner);
        return PJD_LYRIC_ERROR;
    }
    memcpy(o->display,o->staging,o->length+1);o->pending=0;o->visible=1;
    return 0;
}
const char *pjd_lyric_display(pjd_lyric_runtime *r,uintptr_t owner,const char *native) {
    pjd_lyric_object *o=find(r,owner);
    return o && o->visible && o->native==native ? o->display : NULL;
}
