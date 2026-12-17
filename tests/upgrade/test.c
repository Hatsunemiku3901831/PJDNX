#include "extension.h"
#include <sqlite3.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { MAX = 4096, BASE = 221 };
typedef struct { pjd_ext_song song; char key[201],rev[65]; int old; } Item;
static Item items[MAX];
static pjd_ext_song songs[MAX];
static unsigned char table[PJD_EXT_SLOTS][PJD_EXT_STRIDE],saved[sizeof table];
static size_t count;
static char rules[65];
static void (*gate)(uint64_t *,int);

void gate_obs_set(int id,void (*callback)(uint64_t *,int)) { assert(id==PJD_EXT_GATE); gate=callback; }
int gate_obs_present(int id) { return id==PJD_EXT_GATE; }
static void fatal(const char *s) { fprintf(stderr,"adapter failure: %s\n",s); abort(); }

static void read_fixture(const char *path) {
    FILE *f=fopen(path,"rb"); assert(f); char line[512]; size_t bases=0;
    memset(table,0xff,sizeof table);
    while(fgets(line,sizeof line,f)) {
        if(!strncmp(line,"rules\t",6)) { assert(sscanf(line+6,"%64s",rules)==1); }
        else if(!strncmp(line,"base\t",5)) {
            int32_t id; assert(sscanf(line+5,"%d",&id)==1 && bases<BASE);
            memcpy(table[bases],&id,4); uint32_t marker=0xa5000000u+(uint32_t)bases;
            memcpy(table[bases]+16,&marker,4); bases++;
        } else if(!strncmp(line,"song\t",5)) {
            int id,old; assert(count<MAX);
            assert(sscanf(line+5,"%d\t%200[^\t]\t%64[^\t]\t%d",&id,items[count].key,items[count].rev,&old)==4);
            items[count].old=old; items[count].song=(pjd_ext_song){id,items[count].key,items[count].rev};
            songs[count]=items[count].song; count++;
        } else abort();
    }
    fclose(f); assert(bases==BASE && count>=130 && strlen(rules)==64);
    table[BASE][PJD_EXT_STRIDE-1]=0x56; memcpy(saved,table,sizeof table);
}

static void reference(sqlite3_stmt *s,const Item *item,const unsigned char *record) {
    assert(sqlite3_bind_text(s,1,item->key,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,2,item->rev,-1,SQLITE_STATIC)==SQLITE_OK);
    assert(sqlite3_bind_text(s,3,rules,-1,SQLITE_STATIC)==SQLITE_OK);
    int rc=sqlite3_step(s);
    if(item->old) {
        assert(rc==SQLITE_ROW && sqlite3_column_bytes(s,0)==PJD_EXT_STRIDE-4);
        assert(!memcmp(record+4,sqlite3_column_blob(s,0),PJD_EXT_STRIDE-4));
        assert(sqlite3_step(s)==SQLITE_DONE);
    } else assert(rc==SQLITE_DONE);
    assert(sqlite3_reset(s)==SQLITE_OK);
}

static void scan(const char *source,int written) {
    sqlite3 *db=NULL; sqlite3_stmt *stmt=NULL;
    assert(sqlite3_open_v2(source,&db,SQLITE_OPEN_READONLY,NULL)==SQLITE_OK);
    assert(sqlite3_prepare_v2(db,"SELECT data FROM extension_jp108 WHERE song=? AND revision=? AND rules=? AND mode=0",-1,&stmt,NULL)==SQLITE_OK);
    uint64_t r[31]={[20]=(uintptr_t)table,[25]=PJD_EXT_SLOTS,[26]=PJD_EXT_STRIDE}; size_t seen=0;
    do {
        gate(r,12); unsigned char *p=(unsigned char *)(uintptr_t)r[20]; int32_t id; memcpy(&id,p,4);
        if(seen>=PJD_EXT_SLOTS) {
            size_t i=seen-PJD_EXT_SLOTS; assert(i<count);
            if(items[i].old || written) {
                assert(id==items[i].song.pv); reference(stmt,&items[i],p);
                if(!items[i].old) for(size_t j=4;j<PJD_EXT_STRIDE;j++) assert(p[j]==0x6d);
            } else { assert(id==-1); reference(stmt,&items[i],p); }
        }
        gate(r,13); --r[25]; r[20]+=r[26]; assert(++seen<=count+PJD_EXT_SLOTS);
    } while(r[25]);
    assert(seen==count+PJD_EXT_SLOTS && r[20]==(uintptr_t)table+sizeof table);
    assert(!memcmp(saved,table,sizeof table)); sqlite3_finalize(stmt); assert(sqlite3_close(db)==SQLITE_OK);
}

static void save_new(void) {
    for(size_t i=0;i<count;i++) if(!items[i].old) {
        uint64_t r[31]={0}; r[0]=(uint32_t)items[i].song.pv; r[1]=(uintptr_t)table[BASE]; gate(r,1);
        unsigned char *p=(unsigned char *)(uintptr_t)r[1]; assert(p!=table[BASE]);
        memcpy(p,&items[i].song.pv,4); memset(p+4,0x6d,PJD_EXT_STRIDE-4);
    }
    uint64_t r[31]={1}; gate(r,14); r[0]=0; gate(r,15); assert(!memcmp(saved,table,sizeof table));
}

static void commit(void) { uint64_t r[31]={1}; gate(r,14); r[0]=0; gate(r,15); }

int main(int argc,char **argv) {
    assert(argc==5); read_fixture(argv[1]);
    assert(pjd_ext_install((uintptr_t)table-0x4d0e171c,argv[2],songs,count,rules,0,fatal)==SQLITE_OK);
    if(!strcmp(argv[4],"add")) { scan(argv[3],0); save_new(); }
    else if(!strcmp(argv[4],"old")) { scan(argv[3],0); commit(); }
    else if(!strcmp(argv[4],"verify")) scan(argv[3],1);
    else abort();
    pjd_ext_close(); assert(!memcmp(saved,table,sizeof table));
    printf("PASS %s active=%zu base=%d\n",argv[4],count,BASE); return 0;
}
