#include "observer.h"
#ifdef PJD_OBSERVER_LOG
#include <stdio.h>
#include <string.h>
static int report_next_display;
#endif
#include <stdlib.h>
#include <stdint.h>
extern void gate_obs_set(int id,void (*fn)(uint64_t *,int));
extern int gate_obs_present(int id);
static pjd_lyric_runtime *state;
static void (*fail_fn)(const char *);

static int pending(uintptr_t owner) {
    for(size_t i=0;i<PJD_LYRIC_OBJECTS;i++)
        if(state->objects[i].occupied && state->objects[i].owner==owner)
            return state->objects[i].pending;
    return 0;
}
static const char *handle(uint64_t *r,int event) {
    uintptr_t owner=0,native;
    if(event==1 || event==5)owner=(uintptr_t)r[0];
    else if(event==2 || event==4)owner=(uintptr_t)r[20];
    else if(event==3 || event==6)owner=(uintptr_t)r[19];
    else if(event==7)owner=(uintptr_t)r[8];
    else return "lyric: unsupported event";
    if(!owner || owner>UINTPTR_MAX-PJD_LYRIC_BUFFER_OFFSET)return "lyric: invalid owner";
    native=owner+PJD_LYRIC_BUFFER_OFFSET;
    if(event==1 || event==5 || event==6 || event==7) {
        if((event==1 && r[19]!=native) || (event==5 && r[11]!=PJD_LYRIC_BUFFER_OFFSET) ||
           (event==6 && r[21]!=native) || (event==7 && r[9]!=PJD_LYRIC_BUFFER_OFFSET))
            return "lyric: clear registers differ";
        pjd_lyric_clear(state,owner);
    } else if(event==2) {
        if(r[19]!=native || r[2]!=PJD_LYRIC_NATIVE_BYTES || !r[1])return "lyric: copy registers differ";
        const char *src=(const char *)(uintptr_t)r[1];size_t len=0;
        while(len<=PJD_LYRIC_MAX_BYTES && src[len])len++;
        if(len>PJD_LYRIC_MAX_BYTES){pjd_lyric_clear(state,owner);return "lyric: source too long";}
        char *dest=NULL;size_t capacity=0;
        int result=pjd_lyric_prepare(state,owner,(const char *)native,src,len,&dest,&capacity);
        if(result==PJD_LYRIC_ERROR)return "lyric: invalid source or capacity";
        if(result==PJD_LYRIC_LONG){r[19]=(uintptr_t)dest;r[2]=capacity;}
    } else if(event==4) {
        if(r[19]==native) {
            if(pending(owner))return "lyric: unpublished long copy";
        } else if(pjd_lyric_publish(state,owner,(const char *)(uintptr_t)r[19],(size_t)r[0]))
            return "lyric: copy did not match";
#ifdef PJD_OBSERVER_LOG
        else report_next_display=1;
#endif
    } else {
        if(r[21]!=native)return "lyric: display pointer differs";
        const char *display=pjd_lyric_display(state,owner,(const char *)native);
        if(display) {
            r[21]=(uintptr_t)display;
#ifdef PJD_OBSERVER_LOG
            if(report_next_display) {
                fprintf(stderr,"PJDIOS: displaying long lyric (%zu UTF-8 bytes)\n",strlen(display));
                report_next_display=0;
            }
#endif
        }
    }
    return NULL;
}
static void observe(uint64_t *r,int event) {
    const char *error=handle(r,event);
    if(error){fail_fn(error);abort();}
}
int pjd_lyric_observer_install(pjd_lyric_runtime *runtime,void (*fatal)(const char *)) {
    if(!runtime || !fatal || state || !gate_obs_present(PJD_LYRIC_GATE))return -1;
    state=runtime;fail_fn=fatal;gate_obs_set(PJD_LYRIC_GATE,observe);return 0;
}
void pjd_lyric_observer_close(void) {
    if(state)gate_obs_set(PJD_LYRIC_GATE,NULL);
    state=NULL;fail_fn=NULL;
}
