/* Execute isolated NXNative observer stubs, never the guest program.
   Synthetic register files and data mirror the records maintained by the actual adapters. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <inttypes.h>
#include <unicorn/unicorn.h>
#include "fixed.h"
#include "observer.h"

typedef struct {
    int32_t site, entry, ret;
    unsigned arg;
    uint32_t words[12]; /* one B, 11 generated stub words including one original replay */
} Gate;
#include "bound.inc"

#define LEN(a) (sizeof(a)/sizeof((a)[0]))
#ifdef PJD_CHART_MASKS
#define SCORE_SITES 16
#else
#define SCORE_SITES 15
#endif
#define BASE  UINT64_C(0x100000000)
#define TLS   UINT64_C(0x210000000)
#define HOST  UINT64_C(0x220000000)
#define STACK UINT64_C(0x240000000)
#define SP    (STACK+0x800)
#define UC(call) do { uc_err status=(call); if (status!=UC_ERR_OK) { \
    fprintf(stderr,"Unicorn error at line %d: %s\n",__LINE__,uc_strerror(status)); abort(); } } while(0)

static uc_engine *cpu;
static uint8_t table[PJD_EXT_SLOTS][PJD_EXT_STRIDE], saved[sizeof table];
static unsigned char owner[PJD_LYRIC_BUFFER_OFFSET+80];
static pjd_eden_session session;
static int reg_id[31];
static unsigned visits[LEN(observers)], available[30];
static void (*callbacks[30])(uint64_t *,int);

void gate_obs_set(int id,void (*cb)(uint64_t *,int)) {
    assert(id==17 || id==18);
    assert(cb == NULL || !callbacks[id]);
    callbacks[id]=cb;
}
int gate_obs_present(int id) { return id>0 && id<30 && available[id]; }
static void fail(const char *msg) { fprintf(stderr,"unexpected adapter failure %s\n",msg); abort(); }

static void setup(void) {
    UC(uc_open(UC_ARCH_ARM64,UC_MODE_ARM,&cpu));
    UC(uc_mem_map(cpu,BASE,0x200000,UC_PROT_ALL));
    UC(uc_mem_map(cpu,BASE-0x2000000,0x100000,UC_PROT_ALL));
    UC(uc_mem_map(cpu,BASE+PAGE_OFFSET,4096,UC_PROT_READ|UC_PROT_WRITE));
    UC(uc_mem_map(cpu,TLS,4096,UC_PROT_READ|UC_PROT_WRITE));
    UC(uc_mem_map(cpu,HOST,4096,UC_PROT_ALL));
    UC(uc_mem_map(cpu,STACK,4096,UC_PROT_READ|UC_PROT_WRITE));
    uint64_t value=64;
    UC(uc_mem_write(cpu,BASE+PAGE_OFFSET+KGATE_INDEX*8,&value,sizeof value));
    value=HOST;
    UC(uc_mem_write(cpu,TLS+64,&value,sizeof value));
    uint32_t ret=0xd65f03c0;
    UC(uc_mem_write(cpu,HOST,&ret,sizeof ret));
    value=TLS;
    UC(uc_reg_write(cpu,UC_ARM64_REG_TPIDRRO_EL0,&value));
    for(int i=0;i<29;i++)reg_id[i]=UC_ARM64_REG_X0+i;
    reg_id[29]=UC_ARM64_REG_X29;
    reg_id[30]=UC_ARM64_REG_X30;
    for(size_t i=0;i<LEN(observers);i++){
        const Gate *g=&observers[i];
        assert((g->arg&255)<LEN(available));
        available[g->arg&255]++;
        UC(uc_mem_write(cpu,BASE+g->site,g->words,4));
        UC(uc_mem_write(cpu,BASE+g->entry,g->words+1,44));
    }
    assert(available[17]==7 && available[18]==SCORE_SITES);
}

/* Map only isolated data bytes into the emulator at the numerical addresses used
   in the test. This never exposes the host's actual pages to the CPU. */
static void mirror(uintptr_t p,size_t n){
    assert(p && n<=8 && (p&4095)+n<=4096);
    uc_err code=uc_mem_write(cpu,p,(const void *)p,n);
    if(code==UC_ERR_WRITE_UNMAPPED){
        UC(uc_mem_map(cpu,p&~(uintptr_t)4095,4096,UC_PROT_READ|UC_PROT_WRITE));
        UC(uc_mem_write(cpu,p,(const void *)p,n));
    }else UC(code);
}

static void step(int id,int event,uint64_t *r) {
    static const unsigned dest[]={0,1,19,1,28,26,27,20,19,21,20,21};
    size_t i;
    for(i=0;i<LEN(observers);++i)
        if(observers[i].arg==(unsigned)(id+(event<<8)))break;
    assert(i<LEN(observers));
    visits[i]++;
    const Gate *g=&observers[i];
    uint64_t pc,sp=SP,lr;
    UC(uc_reg_write(cpu,UC_ARM64_REG_SP,&sp));
    for(int j=0;j<31;j++)UC(uc_reg_write(cpu,reg_id[j],r+j));
    UC(uc_emu_start(cpu,BASE+g->site,BASE+g->site+4,0,9));
    UC(uc_reg_read(cpu,UC_ARM64_REG_PC,&pc));
    UC(uc_reg_read(cpu,UC_ARM64_REG_X30,&lr));
    UC(uc_reg_read(cpu,UC_ARM64_REG_SP,&sp));
    assert(pc==HOST && sp==SP-16 && lr==BASE+g->ret);
    /* Dispatch by observed return site, not the caller's label. */
    const Gate *actual=NULL;
    for(size_t k=0;k<LEN(observers);k++)if(lr==BASE+observers[k].ret)actual=observers+k;
    assert(actual==g && callbacks[actual->arg&255]);
    for(int j=0;j<=29;j++){
        uint64_t value;
        UC(uc_reg_read(cpu,reg_id[j],&value));assert(value==r[j]);
    }
    callbacks[actual->arg&255](r,(int)(actual->arg>>8));
    for(int j=0;j<29;j++)UC(uc_reg_write(cpu,reg_id[j],r+j));
    uintptr_t writeback=0;
    size_t bytes=0;
    if(id==18 && event<=11){
        writeback=r[dest[event]];bytes=4;mirror(writeback,bytes);
    }else if(id==18 && event==12)mirror(r[20],4);
    else if(id==18 && event==15)mirror(r[22],1);
    else if(id==18 && event==16)mirror(r[0]+0x11d,1);
    else if(id==17 && (event==1 || event>=5)){
        writeback=(uintptr_t)(owner+PJD_LYRIC_BUFFER_OFFSET);bytes=8;mirror(writeback,bytes);
    }
    UC(uc_emu_start(cpu,HOST,BASE+g->site+4,0,6));
    UC(uc_reg_read(cpu,UC_ARM64_REG_PC,&pc));UC(uc_reg_read(cpu,UC_ARM64_REG_SP,&sp));
    assert(pc==BASE+g->site+4 && sp==SP);
    if(writeback)UC(uc_mem_read(cpu,writeback,(void *)writeback,bytes));
    uint64_t x29=r[29],x30=r[30];
    for(int j=0;j<31;j++)UC(uc_reg_read(cpu,reg_id[j],r+j));
    assert(r[29]==x29 && r[30]==x30);
}

#ifdef PJD_CHART_MASKS
/* The fixture uses 0xff as the untouched value. Exercise all 15 subrecords
 * and confirm the getter changes no byte in either record array. */
static void check_charts(uint8_t *record, unsigned editions) {
    uint8_t before[PJD_EXT_STRIDE];
    memcpy(before,record,sizeof before);
    for(unsigned i=0;i<15;i++){
        unsigned off=4+0x120*i;
        uint64_t r[31]={[0]=(uintptr_t)record+off};
        step(18,16,r);
        int present=(i==3 && (editions&1)) || (i==8 && (editions&2));
        assert(r[0]==(present ? 1 : before[off+0x11d]));
    }
    assert(!memcmp(before,record,sizeof before));
}
#endif

static void scan(int stored) {
    uint64_t r[31]={[20]=(uintptr_t)table,[25]=PJD_EXT_SLOTS,[26]=PJD_EXT_STRIDE};
    size_t n=0;
    do{
        step(18,12,r);
        int32_t actual=(int32_t)r[0],expected=-1;
        if(n<LEN(jp_base))expected=jp_base[n];
        else if(stored && n>=PJD_EXT_SLOTS){
            const pjd_ext_song *s=&pjd_eden_extra[n-PJD_EXT_SLOTS];
            expected=s->pv;
            uint32_t marker;
            memcpy(&marker,(void *)(uintptr_t)(r[20]+16),4);
            assert(marker==(uint32_t)s->pv+500);
        }
        assert(actual==expected);
#ifdef PJD_CHART_MASKS
        unsigned editions=0;
        if (n>=PJD_EXT_SLOTS && stored) editions=pjd_extra_masks[n-PJD_EXT_SLOTS];
        else if (n<PJD_EXT_SLOTS && expected>=0 && (size_t)expected<sizeof pjd_native_masks)
            editions=pjd_native_masks[expected];
        check_charts((uint8_t *)(uintptr_t)r[20],editions);
#endif
        step(18,13,r); /* The replayed SUBS actually decrements the count. */
        uint64_t flags;
        UC(uc_reg_read(cpu,UC_ARM64_REG_NZCV,&flags));
        assert(((flags>>30)&1)==(r[25]==0));
        r[20]+=r[26]; /* Next guest ADD is modeled, never executed. */
        ++n;assert(n<=PJD_EXT_SLOTS+LEN(pjd_eden_extra));
    }while(r[25]);
    assert(n==PJD_EXT_SLOTS+LEN(pjd_eden_extra) && r[20]==(uintptr_t)table+sizeof table);
}

static void write_one(size_t index) {
    static const unsigned dest[]={0,1,19,1,28,26,27,20,19,21,20,21};
    int event=(int)(index%11)+1;
    uint64_t r[31]={0};
    int32_t pv=pjd_eden_extra[index].pv,observed;
    r[event==2 || event==7 || event==8]=(uint32_t)pv;
    r[dest[event]]=(uintptr_t)table[LEN(jp_base)];
    step(18,event,r);
    uint8_t *ptr=(uint8_t *)(uintptr_t)r[dest[event]];
    assert(ptr!=table[LEN(jp_base)]);
    memcpy(&observed,ptr,4);assert(observed==pv);
    uint32_t marker=(uint32_t)pv+500;
    memcpy(ptr+16,&marker,4);
#ifdef PJD_CHART_MASKS
    check_charts(ptr,pjd_extra_masks[index]);
#endif
}

static void clear(int event) {
    uintptr_t a=(uintptr_t)owner,b=a+PJD_LYRIC_BUFFER_OFFSET;
    uint64_t r[31]={[0]=a,[19]=event==1?b:a,[21]=b,[8]=a,[9]=PJD_LYRIC_BUFFER_OFFSET,
                    [11]=PJD_LYRIC_BUFFER_OFFSET};
    step(17,event,r);
    assert(!memcmp(owner+PJD_LYRIC_BUFFER_OFFSET,"\0\0\0\0\0\0\0\0",8));
}

static void display(const char *line,unsigned n,int id,int color) {
    uintptr_t dst=(uintptr_t)owner+PJD_LYRIC_BUFFER_OFFSET;
    clear(1);
    if(n){
        uint64_t r[31]={[1]=(uintptr_t)line,[2]=76,[19]=dst,[20]=(uintptr_t)owner,[21]=(uint32_t)id};
        step(17,2,r);
        assert(r[0]==r[19] && r[2]>n && (r[0]==dst)==(n<=75));
        memcpy((void *)(uintptr_t)r[0],line,n+1); /* Simulate the bounded string copy. */
        r[0]=n;
        step(17,4,r);
    }
    uint64_t d[31]={[19]=(uintptr_t)owner,[21]=dst,[3]=(uint32_t)color};
    step(17,3,d);
    assert(d[1]==d[21] && (d[1]==dst)==(n<=75) && d[3]==(uint32_t)color);
    assert(!memcmp((const void *)(uintptr_t)d[1],line,n+1));
    assert(owner[PJD_LYRIC_BUFFER_OFFSET+76]==0x53);
}

static void exercise(const char *path) {
    FILE *fp=fopen(path,"rb");assert(fp);
    char magic[4];
    assert(fread(magic,4,1,fp)==1 && !memcmp(magic,"LYR1",4));
    unsigned charts=0,events=0,longs=0;
    for(;;){
        int kind=fgetc(fp);
        if(kind==EOF)break;
        int64_t time;int32_t id,color;uint16_t bytes;
        assert(fread(&time,8,1,fp)==1 && fread(&id,4,1,fp)==1 && fread(&color,4,1,fp)==1);
        assert(fread(&bytes,2,1,fp)==1 && bytes<=255);
        if(!kind){
            clear(5+(charts%3));
            if(charts<LEN(pjd_eden_extra))write_one(charts);
            ++charts;
            continue;
        }
        assert(kind==1 && time>=0 && id>=-1 && id<150);
        char value[256];assert(fread(value,1,bytes,fp)==bytes);value[bytes]=0;
        display(value,bytes,id,color);
        ++events;longs+=bytes>75;
    }
    fclose(fp);
    assert(charts>=LEN(pjd_eden_extra) && events>0 && longs>0);
    uint64_t regs[31]={[0]=1,[19]=0x11223344,[22]=(uintptr_t)table};
    step(18,14,regs);assert(regs[0]==regs[19]);
    regs[0]=0;step(18,15,regs);
    unsigned total=0;
    for(size_t i=0;i<LEN(observers);i++){ assert(visits[i]);total+=visits[i]; }
    printf("combined replay PASS observers=%zu dispatches=%u charts=%u lyrics=%u wide=%u\n",
           LEN(observers),total,charts,events,longs);
}

int main(int argc,char **argv) {
    assert(argc==7 && LEN(observers)==7+SCORE_SITES);
    memset(table,0xff,sizeof table);
    for(size_t i=0;i<LEN(jp_base);i++)memcpy(table[i],jp_base+i,4);
    memcpy(saved,table,sizeof table);
    memset(owner,0x53,sizeof owner);
    setup();
    const char *db=argv[1];
    uintptr_t address=(uintptr_t)table-PJD_EDEN_RECORD_TABLE;
    const char *build=argv[4], *manifest=argv[5], *object=argv[6];
    assert(pjd_eden_start_fixed(&session,address,db,"other",manifest,object,fail)==-1);
    assert(pjd_eden_start_fixed(&session,address,db,build,"other",object,fail)==-1);
    assert(pjd_eden_start_fixed(&session,address,db,build,manifest,"other",fail)==-1);
    assert(!callbacks[17] && !callbacks[18] && !session.attached);
    for(int missing=17;missing<=18;missing++){
        unsigned count=available[missing];
        available[missing]=0;
        assert(pjd_eden_start_fixed(&session,address,db,build,manifest,object,fail)!=0);
        assert(!callbacks[17] && !callbacks[18]);
        available[missing]=count;
    }
    assert(pjd_eden_start(&session,(uintptr_t)table,db,pjd_eden_extra,0,PJD_EDEN_SCORE_RULES,fail)!=0);
    assert(!callbacks[17] && !callbacks[18]);
    assert(!pjd_eden_start_fixed(&session,address,db,build,manifest,object,fail));
    assert(callbacks[17] && callbacks[18]);
    int writing=!strcmp(argv[3],"write");
    scan(!writing);
    if(writing)exercise(argv[2]);
    else printf("combined reload PASS records=%zu+%zu\n",LEN(jp_base),LEN(pjd_eden_extra));
    assert(!memcmp(saved,table,sizeof table));
    pjd_eden_stop(&session);
    assert(!callbacks[17] && !callbacks[18]);
    UC(uc_close(cpu));
    return 0;
}
