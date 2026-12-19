// Memory accounting: when DM_MEMSTAT=<tsv path> is set, one line is logged per second (common to Mac / iOS).
//   DM_MEMSTAT_WALK=<N>: run the region walk below every N seconds (default 1); lines between walks repeat the last walk's class columns while the totals (task_info) stay per second (between walks, unattributed reflects the footprint delta since the last walk).
//   The walk is the costly part: vm_region_recurse_64 over the whole address space (~9.4 M cycles/frame on another core in OoT), every second; setting DM_MEMSTAT_WALK=30 cuts the memstat thread's CPU ~25x while keeping per-second totals.
//   Totals: phys_footprint (task_info TASK_VM_INFO, which the iOS memory limit is based on), os_proc_available_memory (iOS only), Metal currentAllocatedSize
//   Breakdown: walk this process's VM regions (vm_region_recurse_64, VM_REGION_SUBMAP_INFO_64), classify by region, and for each class record
//         virtual = address space size (reserved-only counts too), resident = pages_resident, charged = dirty pages + compressed/swapped-out pages, deduplicated by VM object (≈ the part that goes into phys_footprint)
//         dedup key = (object id, offset within the object); reason for dedup: Metal wraps the guest memory pool with "no copy", so the same object is mapped in several places (share_mode TRUESHARED, ref_count>1), and summing region by region would double count;
// measured on Mac, after per-object dedup Σcharged is 2,139 MiB against phys_footprint 2,111 MiB (+1.3%)
//   Classes: guest (the whole guest address space block, including the SetHeapSize heap, alias, stacks; data read from RomFS through pread also lands here), code (embedded / loaded module images),
//         malloc (host heap), gpu (IOAccelerator / IOSurface / Metal tagged regions), stack, file (file mappings), other
//   The part where charged ≠ phys_footprint (GPU private memory accounted by IOKit is not in any VM region) is listed separately as "unattributed" = footprint − Σcharged.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <TargetConditionals.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach/vm_statistics.h>
#include <stdatomic.h>
#if TARGET_OS_IPHONE
#include <os/proc.h>
#endif
#include "dm.h"

void svc_guest_range(uint8_t **base, size_t *size);
enum { C_GUEST, C_CODE, C_MALLOC, C_GPU, C_STACK, C_FILE, C_OTHER, NC };
enum { C_SYS = NC, NCC };
static const char *k_cls[NCC] = {"guest", "code", "malloc", "gpu", "stack", "file", "other", "system"};

static int classify(vm_address_t a, const vm_region_submap_info_data_64_t *in) {
    uint8_t *gb; size_t gs; svc_guest_range(&gb, &gs);
    if (gb && a >= (vm_address_t)gb && a < (vm_address_t)gb + gs) return C_GUEST;
    for (int i = 0; i < g_nmod; i++)
        if (a >= (vm_address_t)g_mod[i].base && a < (vm_address_t)g_mod[i].base + g_mod[i].size) return C_CODE;
    switch (in->user_tag) {
        case VM_MEMORY_MALLOC: case VM_MEMORY_MALLOC_SMALL: case VM_MEMORY_MALLOC_LARGE: case VM_MEMORY_MALLOC_HUGE:
        case VM_MEMORY_MALLOC_TINY: case VM_MEMORY_MALLOC_LARGE_REUSABLE: case VM_MEMORY_MALLOC_LARGE_REUSED:
        case VM_MEMORY_MALLOC_NANO: case VM_MEMORY_MALLOC_MEDIUM: return C_MALLOC;
        case VM_MEMORY_IOACCELERATOR: case VM_MEMORY_IOSURFACE: case VM_MEMORY_IOKIT: return C_GPU;
        case VM_MEMORY_STACK: return C_STACK;
    }
    if (in->external_pager) return C_FILE;
    return C_OTHER;
}

// Top-level span of the dyld shared cache: [first, last) of VM_MEMORY_SHARED_PMAP / VM_MEMORY_UNSHARED_PMAP submaps.
// Walking at depth=0 avoids descending silently into adjacent shared-cache submaps (a persistent depth>0 skipped
// is_submap on the next submap, misclassifying ~55 GB of dyld shared cache into "file" and "other tag 0" and crowding
// out real mappings from top file / top other). Only mach calls: safe in the crash signal handler.
static void shared_pmap_span(uint64_t *lo_out, uint64_t *hi_out) {
    uint64_t lo = UINT64_MAX, hi = 0;
    vm_address_t a = 0; vm_size_t sz;
    for (;;) {
        natural_t depth = 0;
        vm_region_submap_info_data_64_t in; mach_msg_type_number_t cnt = VM_REGION_SUBMAP_INFO_COUNT_64;
        if (vm_region_recurse_64(mach_task_self(), &a, &sz, &depth, (vm_region_recurse_info_t)&in, &cnt) != KERN_SUCCESS) break;
        if (in.is_submap && (in.user_tag == VM_MEMORY_SHARED_PMAP || in.user_tag == VM_MEMORY_UNSHARED_PMAP)) {
            uint64_t s = (uint64_t)a, e = s + (uint64_t)sz;
            if (s < lo) lo = s;
            if (e > hi) hi = e;
        }
        if (!sz || sz > UINT64_MAX - (uint64_t)a) break;
        a += sz;
    }
    *lo_out = lo < hi ? lo : 0;
    *hi_out = lo < hi ? hi : 0;
}

static int classify_top(vm_address_t a, vm_size_t sz, const vm_region_submap_info_data_64_t *in, uint64_t sh_lo, uint64_t sh_hi) {
    int c = classify(a, in);
    if (c == C_GUEST || c == C_CODE) return c;
    uint64_t s = (uint64_t)a, e = s + (uint64_t)sz;
    if (in->is_submap || (sh_hi > sh_lo && s >= sh_lo && e <= sh_hi)) return C_SYS;
    return c;
}

// DM_MEMSTAT_DUMP=seconds: once elapsed time reaches that second, write every top-level VM region ≥1 MiB (virtual or resident) line by line to <tsv>.regions
int dm_memstat_dump_regions(const char *path) {
    FILE *f = fopen(path, "w"); if (!f) return 0;
    fprintf(f, "start\tsize MiB\tclass\tuser_tag\tshare_mode\tobj_id\tref_count\tresident MiB\tdirty MiB\tswapped MiB\tfile\n");
    uint64_t sh_lo = 0, sh_hi = 0;
    shared_pmap_span(&sh_lo, &sh_hi);
    vm_address_t a = 0; vm_size_t sz; vm_size_t pg = vm_page_size;
    for (;;) {
        natural_t depth = 0;
        vm_region_submap_info_data_64_t in; mach_msg_type_number_t cnt = VM_REGION_SUBMAP_INFO_COUNT_64;
        if (vm_region_recurse_64(mach_task_self(), &a, &sz, &depth, (vm_region_recurse_info_t)&in, &cnt) != KERN_SUCCESS) break;
        int c = classify_top(a, sz, &in, sh_lo, sh_hi);
        if (sz >= (1ull << 20) || ((uint64_t)in.pages_resident * pg >> 20) >= 1)
            fprintf(f, "%#lx\t%lu\t%s\t%u\t%u\t%#x\t%u\t%llu\t%llu\t%llu\t%d\n", a, sz >> 20, k_cls[c], in.user_tag, in.share_mode,
                    in.object_id, in.ref_count, (uint64_t)in.pages_resident * pg >> 20, (uint64_t)in.pages_dirtied * pg >> 20, (uint64_t)in.pages_swapped_out * pg >> 20, in.external_pager);
        if (!sz || sz > UINT64_MAX - (uint64_t)a) break;
        a += sz;
    }
    fclose(f);
    return 1;
}

// The address-space census the crash handler writes after every crash and abort (crash.c on_crash): how much of the process's address space each class holds, the largest free gaps
// between the lowest and highest address the task may use (TASK_VM_INFO min / max_address) and the thread count. An iPhone without the extended-virtual-addressing entitlement has
// a few GB of address space (docs/reference/memory.md): a thread's stack, a realloc or a Metal heap that finds no room aborts there with the footprint far below the memory limit
// (GitHub issue #2444). Regions inside a submap (the dyld shared cache) are "system" here and never a gap. Only mach calls and fprintf: it runs in the signal handler
static void vm_fmt_size(char *b, size_t n, uint64_t v) {
    if (v >= (1ull << 30)) snprintf(b, n, "%.2f GB", v / 1073741824.0);
    else if (v >= (1ull << 20)) snprintf(b, n, "%.2f MB", v / 1048576.0);
    else if (v >= (1ull << 10)) snprintf(b, n, "%.1f KB", v / 1024.0);
    else snprintf(b, n, "%llu B", (unsigned long long)v);
}
typedef struct { uint64_t addr, size; uint32_t tag, prot; } vm_top_reg_t;
static void vm_top_add(vm_top_reg_t top[4], uint64_t addr, uint64_t size, uint32_t tag, uint32_t prot) {
    for (int i = 0; i < 4; i++) {
        if (size > top[i].size) {
            for (int j = 3; j > i; j--) top[j] = top[j - 1];
            top[i] = (vm_top_reg_t){addr, size, tag, prot};
            return;
        }
    }
}
void dm_vm_census(FILE *f) {
    uint64_t virt[NCC] = {0}, rcnt[NCC] = {0}, gap[3] = {0}, gap_at = 0, prev = 0, lo = 0, hi = 0, nreg = 0, tag[256] = {0};   // tag: "other" by VM user tag
    vm_top_reg_t top_file[4] = {{0}}, top_other[4] = {{0}};
    task_vm_info_data_t vi; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n) == KERN_SUCCESS && n >= TASK_VM_INFO_REV2_COUNT) { lo = vi.min_address; hi = vi.max_address; }
    prev = lo;
    uint64_t sh_lo = 0, sh_hi = 0;
    shared_pmap_span(&sh_lo, &sh_hi);
    vm_address_t a = 0; vm_size_t sz;
    for (;;) {
        natural_t depth = 0;
        vm_region_submap_info_data_64_t in; mach_msg_type_number_t cnt = VM_REGION_SUBMAP_INFO_COUNT_64;
        if (vm_region_recurse_64(mach_task_self(), &a, &sz, &depth, (vm_region_recurse_info_t)&in, &cnt) != KERN_SUCCESS) break;
        uint64_t s = a, e = (uint64_t)a + sz;
        if (s > prev) {   // free address space between the last region and this one: keep the three largest
            uint64_t g = s - prev;
            if (g > gap[0]) { gap[2] = gap[1]; gap[1] = gap[0]; gap[0] = g; gap_at = prev; } else if (g > gap[1]) { gap[2] = gap[1]; gap[1] = g; } else if (g > gap[2]) gap[2] = g;
        }
        if (e > prev) prev = e;
        int c = classify_top(a, sz, &in, sh_lo, sh_hi); virt[c] += sz; rcnt[c]++; nreg++;
        if (c == C_FILE) vm_top_add(top_file, s, (uint64_t)sz, in.user_tag, (uint32_t)in.protection);
        if (c == C_OTHER) {
            tag[in.user_tag & 255] += sz;
            if (in.user_tag != VM_MEMORY_GUARD) vm_top_add(top_other, s, (uint64_t)sz, in.user_tag, (uint32_t)in.protection);
        }
        if (!sz || sz > UINT64_MAX - (uint64_t)a) break;
        a += sz;
    }
    if (hi > prev) { uint64_t g = hi - prev; if (g > gap[0]) { gap[2] = gap[1]; gap[1] = gap[0]; gap[0] = g; gap_at = prev; } else if (g > gap[1]) { gap[2] = gap[1]; gap[1] = g; } else if (g > gap[2]) gap[2] = g; }
    uint64_t used = 0; for (int c = 0; c < NCC; c++) used += virt[c];
    thread_act_array_t th; mach_msg_type_number_t nt = 0; int threads = -1;
    if (task_threads(mach_task_self(), &th, &nt) == KERN_SUCCESS) {
        threads = (int)nt;
        for (mach_msg_type_number_t i = 0; i < nt; i++) mach_port_deallocate(mach_task_self(), th[i]);
        vm_deallocate(mach_task_self(), (vm_address_t)th, nt * sizeof *th);
    }
    const double G = 1073741824.0;
    char g0[32], g1[32], g2[32]; vm_fmt_size(g0, sizeof g0, gap[0]); vm_fmt_size(g1, sizeof g1, gap[1]); vm_fmt_size(g2, sizeof g2, gap[2]);
    fprintf(f, "[dm] address space: %.2f GB in %llu regions between %#llx and %#llx (%.2f GB); largest free %s at %#llx, then %s and %s; threads %d\n",
            used / G, (unsigned long long)nreg, (unsigned long long)lo, (unsigned long long)hi, (hi - lo) / G, g0, (unsigned long long)gap_at, g1, g2, threads);
    fprintf(f, "[dm] address space by class (GB):");
    for (int c = 0; c < NCC; c++) fprintf(f, " %s %.2f", k_cls[c], virt[c] / G);
    fprintf(f, "; footprint %.2f GB; other by VM tag:", vi.phys_footprint / G);
    for (int k = 0; k < 3; k++) {   // the three largest tags of "other" (mach/vm_statistics.h VM_MEMORY_*; 0 = untagged, which holds plain mmap reservations)
        int best = -1; for (int t = 0; t < 256; t++) if (tag[t] && (best < 0 || tag[t] > tag[best])) best = t;
        if (best < 0) break;
        fprintf(f, " %d %.2f", best, tag[best] / G); tag[best] = 0;
    }
    fputc('\n', f);
    fprintf(f, "[dm] address space regions: malloc %llu, gpu %llu, file %llu, other %llu; top file:",
            (unsigned long long)rcnt[C_MALLOC], (unsigned long long)rcnt[C_GPU], (unsigned long long)rcnt[C_FILE], (unsigned long long)rcnt[C_OTHER]);
    for (int i = 0; i < 4 && top_file[i].size; i++) {
        char sb[32]; vm_fmt_size(sb, sizeof sb, top_file[i].size);
        uint32_t pr = top_file[i].prot;
        fprintf(f, " %#llx+%s(%c%c%c)", (unsigned long long)top_file[i].addr, sb,
                (pr & VM_PROT_READ) ? 'r' : '-', (pr & VM_PROT_WRITE) ? 'w' : '-', (pr & VM_PROT_EXECUTE) ? 'x' : '-');
    }
    fprintf(f, "; top other(!31):");
    for (int i = 0; i < 4 && top_other[i].size; i++) {
        char sb[32]; vm_fmt_size(sb, sizeof sb, top_other[i].size);
        uint32_t pr = top_other[i].prot;
        fprintf(f, " %#llx+%s(tag=%u,%c%c%c)", (unsigned long long)top_other[i].addr, sb, top_other[i].tag,
                (pr & VM_PROT_READ) ? 'r' : '-', (pr & VM_PROT_WRITE) ? 'w' : '-', (pr & VM_PROT_EXECUTE) ? 'x' : '-');
    }
    fputc('\n', f);
}

int dm_memstat_walk_interval(const char *s) {
    if (!s || s[0] < '0' || s[0] > '9') return 1;
    errno = 0;
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (errno != 0 || !end || *end != '\0' || v < 1 || v > INT_MAX) return 1;
    return (int)v;
}

int dm_memstat_dump_at(const char *s) {
    if (!s || s[0] < '0' || s[0] > '9') return -1;
    errno = 0;
    char *end = NULL;
    long v = strtol(s, &end, 10);
    if (errno != 0 || !end || *end != '\0' || v < 0 || v > INT_MAX) return -1;
    return (int)v;
}

// Match the %.0f elapsed seconds printed in memstat.tsv so a run that logs second N never misses DM_MEMSTAT_DUMP=N when each walk + sleep(1) exceeds 1 s.
int dm_memstat_should_dump(int dump_at, double elapsed_s) {
    return dump_at >= 0 && elapsed_s + 0.5 >= (double)dump_at;
}


#include <sys/mman.h>
#include <pthread/qos.h>
#include <mach/vm_map.h>
#define C2_PACK __attribute__((packed))
#define RELAX memory_order_relaxed
#define FRAME dm_nvn_frame_count()
uint64_t own_hook_submission(void);
int dm_c2_trace, dm_c2_probe;
static unsigned period=5,pg;
static _Atomic unsigned menu;
static _Atomic int probing, modules_ready, as_ready;
static pthread_mutex_t event_mu=PTHREAD_MUTEX_INITIALIZER;
typedef struct C2_PACK {
    uint32_t rid; uint16_t kind,role; uint64_t lo,len; uint32_t first,pages; char name[24];
} Range;
typedef struct { Range r; _Atomic uint64_t *bits; unsigned words; uint64_t textEnd; } Area;
static Area areas[64];
static _Atomic unsigned published;
static unsigned words,pages;
static _Atomic int layout_error;
typedef struct C2_PACK {
    uint64_t ord,ns,frame; uint16_t op,why; uint32_t flags; uint64_t key,lo,len,aux,alen;
} Event;
static Event *events[2];
static unsigned ne,bank,drops;
static uint64_t ordinal;
static struct { _Atomic uint64_t calls,total,in,out,unknown; } counts[C2_CHANNEL_COUNT];
typedef struct C2_PACK { uint16_t cid,path,sub; uint8_t op,q; char name[48]; } Channel;
#define C2_DESC(id,p,s,o,q) {C2_##id+1,p,s,o,q,#id},
static const Channel channels[]={ C2_CHANNELS(C2_DESC) };
#undef C2_DESC

static void c2_area(int kind,int role,uint8_t *base,size_t len,const char *name,uint64_t text) {
    if (!len) return;
    unsigned n=published;
    unsigned np=(unsigned)((len+pg-1)/pg), nw=(np+63)/64;
    Area *a=&areas[n];
    a->r=(Range){n+1,kind,role,(uintptr_t)base,len,words*64,np};
    strlcpy(a->r.name,name,sizeof a->r.name);
    a->bits=calloc((size_t)nw*C2_CHANNEL_COUNT,sizeof *a->bits);
    if (!a->bits) { layout_error=1; LOG("[c2] error op=layout err=%d sample=0",errno); return; }
    a->words=nw; a->textEnd=text;
    words+=nw; pages+=np;
    atomic_store_explicit(&published,n+1,memory_order_release);
}
void dm_c2_module(module_t *m) {
    if (modules_ready) return; // fixed initial load, not dynamic NROs
    int i=(int)(m-g_mod);
    uint64_t end=(uintptr_t)m->base+m->text_end;
    pthread_mutex_lock(&event_mu);
    int main_image=!strcmp(m->name,"main");
    if (main_image && m->patch_off<0 && !m->nro && m->key_page_off>m->file_image_len) {
        c2_area(1,i,m->base,m->file_image_len,"main.file",end);
        c2_area(2,i,m->base+m->file_image_len,m->key_page_off-m->file_image_len,"main.bss",0);
        c2_area(3,i,m->base+m->key_page_off,m->size-m->key_page_off,"main.tail",0);
    } else {
        if (main_image) { layout_error=1; LOG("[c2] error op=layout err=%d sample=0",EINVAL); }
        c2_area(4,i,m->base,m->size,m->name,end);
    }
    pthread_mutex_unlock(&event_mu);
}
void dm_c2_modules_ready(void) { modules_ready=1; }
void dm_c2_as(uint8_t *b,size_t len,uint8_t *h,size_t hn,size_t sn,size_t an) {
    pthread_mutex_lock(&event_mu);
    c2_area(5,65535,h,hn,"heap",0);
    c2_area(7,65535,h+hn,sn,"stack",0);
    c2_area(6,65535,h+hn+sn,an,"alias",0);
    c2_area(8,65535,b,h-b,"reserved",0);
    pthread_mutex_unlock(&event_mu);
    as_ready=1;
}
void dm_c2_menu(void) { menu++; }
void dm_c2_event(unsigned op,unsigned why,unsigned flags,uintptr_t key,uintptr_t lo,uint64_t len,uintptr_t aux,uint64_t alen) {
    uint64_t t=now_ns(),f=FRAME;
    pthread_mutex_lock(&event_mu);
    if (ne<4096) events[bank][ne++]=(Event){++ordinal,t,f,op,why,flags,key,lo,len,aux,alen};
    else drops++;
    pthread_mutex_unlock(&event_mu);
}
void dm_c2_span(unsigned id,uintptr_t addr,uint64_t span,uint64_t bytes) {
    unsigned nr=atomic_load_explicit(&published,memory_order_acquire);
    span=MIN(span,UINTPTR_MAX-addr);
    uint64_t inside=0;
    for (unsigned i=0;i<nr && span;i++) {
        Area *a=&areas[i]; uintptr_t base=a->r.lo,end=base+a->r.len;
        if (addr>=end || addr+span<=base) continue;
        uintptr_t l=MAX(addr,base),h=MIN(addr+span,end);
        inside+=h-l;
        unsigned first=(l-base)/pg,last=(h-base-1)/pg;
        _Atomic uint64_t *plane=a->bits+id*a->words;
        for (unsigned w=first/64;w<=last/64;w++) {
            uint64_t mask=UINT64_MAX;
            if (w==first/64) mask<<=first%64;
            if (w==last/64) mask&=UINT64_MAX>>(63-last%64);
            atomic_fetch_or_explicit(plane+w,mask,RELAX);
        }
        if (inside==span) break;
    }
    atomic_fetch_add_explicit(&counts[id].calls,1,RELAX);
    if (!bytes) { atomic_fetch_add_explicit(&counts[id].unknown,1,RELAX); return; }
    atomic_fetch_add_explicit(&counts[id].total,bytes,RELAX);
    uint64_t in=inside==0 ? 0 : inside==span ? bytes : (uint64_t)((__uint128_t)bytes*inside/span);
    if (in) atomic_fetch_add_explicit(&counts[id].in,in,RELAX);
    if (in<bytes) atomic_fetch_add_explicit(&counts[id].out,bytes-in,RELAX);
}

// Only memstat_thread writes the stream. Each table carries its own observation interval.
typedef struct C2_PACK {
    uint16_t type,flags; uint32_t size,seq,sample,tag,rows; uint64_t t0,f0,t1,f1;
} Header;
typedef struct C2_PACK {
    uint64_t elapsed,fp,internal,compressed; int64_t graphics; uint64_t metal,avail,remaining;
    int32_t kr; uint32_t walk; uint64_t sub; uint32_t decompressions;
} Tick;
typedef struct C2_PACK {
    uint64_t lo,len,off; uint32_t object,prot,res,dirty,swapped; uint8_t external,share; uint16_t tag;
} Leaf;
static Leaf *leaves;
static unsigned nl,leaf_cap;
static Tick tick;
static FILE *raw;
static unsigned seq,sample,tag,flags,status;
static uint64_t run,written,write_ns;
static void c2_write(const void *data,size_t len) {
    if (!raw || !len) return;
    if (fwrite(data,1,len,raw)!=len) {
        LOG("[c2] error op=write err=%d sample=%u",errno,sample);
        fclose(raw); raw=NULL;
    } else written+=len;
}
static void c2_record(unsigned type,const void *data,unsigned rows,unsigned size,uint64_t t,uint64_t f) {
    uint64_t start=now_ns();
    Header header={type,flags,size,++seq,sample,tag,rows,t,f,start,FRAME};
    c2_write(&header,sizeof header);
    c2_write(data,size);
    write_ns+=now_ns()-start;
}
void dm_c2_table(unsigned type,const void *data,unsigned count,unsigned stride,uint64_t t,uint64_t f) {
    if (type==14) for (unsigned i=0;i<count;i++) {
        uint32_t missing;
        memcpy(&missing,(const char *)data+(i+1)*stride-4,4);
        if (missing) { flags|=8; status|=8; }
    }
    c2_record(type,data,count,count*stride,t,f);
}
static void c2_leaf(uint64_t a,uint64_t sz,const vm_region_submap_info_data_64_t *in) {
    unsigned n=published;
    for (unsigned i=0;i<n;i++) {
        Range r=areas[i].r;
        if (a>=r.lo+r.len || a+sz<=r.lo) continue;
        if (nl==leaf_cap) {
            leaf_cap=leaf_cap*2+128;
            leaves=realloc(leaves,leaf_cap*sizeof *leaves);
        }
        leaves[nl++]=(Leaf){a,sz,in->offset,in->object_id,in->protection,in->pages_resident,in->pages_dirtied,
                            in->pages_swapped_out,in->external_pager,in->share_mode,in->user_tag};
        break;
    }
}
static void c2_drain(unsigned nr) {
    typedef struct C2_PACK { uint16_t cid,pad; uint64_t calls,total,in,out,unknown; } Count;
    typedef struct C2_PACK { uint16_t cid; uint32_t word; uint64_t mask; } Bits;
    static Bits *bits;
    static unsigned cap;
    Count rows[C2_CHANNEL_COUNT];
    uint64_t t=now_ns(),f=FRAME;
    for (unsigned j=0;j<C2_CHANNEL_COUNT;j++)
        rows[j]=(Count){j+1,0,counts[j].calls,counts[j].total,counts[j].in,counts[j].out,counts[j].unknown};
    dm_c2_table(6,rows,C2_CHANNEL_COUNT,sizeof *rows,t,f);
    t=now_ns(); f=FRAME;
    unsigned n=0;
    for (unsigned i=0;i<nr;i++) {
        Area *a=&areas[i];
        for (unsigned j=0;j<C2_CHANNEL_COUNT;j++) {
            _Atomic uint64_t *p=a->bits+j*a->words;
            for (unsigned k=0;k<a->words;k++) {
                if (!atomic_load_explicit(p+k,RELAX)) continue;
                if (n==cap) { cap=cap*2+1024; bits=realloc(bits,cap*sizeof *bits); }
                bits[n++]=(Bits){j+1,a->r.first/64+k,atomic_exchange_explicit(p+k,0,RELAX)};
            }
        }
    }
    dm_c2_table(7,bits,n,sizeof *bits,t,f);
}

static uint64_t worst,missed,vm_ns,zero_ns;
static uint64_t *zero_page;

// ZERO follows its PAGE. Never load from a guest pointer on this thread.
// The reader reproduces the selection, including chunks where all reads failed.
static void c2_zero(Range r,unsigned start,unsigned n,const char *vec) {
    uint64_t t=now_ns(),f=FRAME;
    unsigned width=(n+7)/8;
    struct C2_PACK { uint32_t rid,start,n; uint8_t bits[1024]; } z={r.rid,start,n};
    int seen=0;
    for (unsigned i=0;i<n;i++) {
        int out=vec[i]&MINCORE_PAGED_OUT;
        if (out ? !tag : !(vec[i]&MINCORE_INCORE)) continue;
        uintptr_t addr=r.lo+((uint64_t)start+i)*pg;
        uint64_t hash=((addr/pg)^(out ? tag : sample))*0x9e3779b97f4a7c15ULL;
        if (out ? (hash>>58)!=0 : (!tag && (hash>>60)!=0)) continue;
        vm_size_t got=0;
        if (vm_read_overwrite(mach_task_self(),addr,pg,(vm_address_t)zero_page,&got)!=KERN_SUCCESS || got!=pg) continue;
        seen=1;
        z.bits[i/8]|=1u<<(i%8);
        unsigned j=0;
        while (j<pg/8 && !zero_page[j]) j++;
        if (j==pg/8) z.bits[width+i/8]|=1u<<(i%8);
    }
    zero_ns+=now_ns()-t;
    if (seen) c2_record(16,&z,n,12+2*width,t,f);
}
static void c2_pages(Range r) {
    struct C2_PACK { uint32_t rid,start; int32_t err; uint32_t reserved; char vec[4096]; } chunk;
    for (unsigned i=0;i<r.pages;) {
        unsigned n=MIN(r.pages-i,(16u<<20)/pg);
        chunk.rid=r.rid; chunk.start=i; chunk.reserved=0;
        uint64_t f=FRAME,t=now_ns();
        chunk.err=0;
        for (unsigned j=0;j<n;) {
            unsigned count=MIN(n-j,(4u<<20)/pg);
            uint64_t begin=now_ns();
            int rc=mincore((void *)(r.lo+((uint64_t)i+j)*pg),(size_t)count*pg,chunk.vec+j);
            if (rc) chunk.err=errno;
            uint64_t dt=now_ns()-begin;
            vm_ns+=dt; worst=MAX(worst,dt);
            if (rc) break;
            j+=count;
        }
        if (chunk.err) { missed+=n; status|=2; }
        c2_record(4,&chunk,n,16+(chunk.err ? 0:n),t,f);
        if (!chunk.err && (r.kind==2 || r.kind==5 || r.kind==6 || r.kind==7 || r.kind==9))
            c2_zero(r,i,n,chunk.vec);
        i+=n;
    }
}
static void c2_check(uintptr_t a) {
    struct C2_PACK { uint64_t va; int disp,refs,kr; } row={a};
    int d=0,r=0;
    uint64_t t=now_ns(),f=FRAME;
    row.kr=vm_map_page_query(mach_task_self(),a,&d,&r);
    row.disp=d; row.refs=r;
    dm_c2_table(15,&row,1,sizeof row,t,f);
}
static int c2_order(const void *a,const void *b) {
    const dm_c2_pool *l=a,*r=b;
    return (l->lo>r->lo)-(l->lo<r->lo);
}
static void c2_snapshot(unsigned nr,uint64_t *metal) {
    static dm_c2_pool *pools;
    if (!pools) pools=calloc(4096,sizeof *pools);
    uint64_t t=now_ns(),f=FRAME,w,h;
    unsigned total=dm_c2_pools(pools,4096,&w,&h),n=MIN(total,4096u);
    if (total>n) { flags|=8; status|=8; }
    dm_c2_table(9,pools,n,sizeof *pools,t,f);
    struct C2_PACK { uint16_t site,pad; uint64_t wait,hold; uint32_t missing; } cost={1,0,w,h,total-n};
    dm_c2_table(14,&cost,1,sizeof cost,t,f);
    dm_c2_metal();
    *metal=now_ns()-t;
    for (unsigned i=0;i<nr;i++) {
        Range r=areas[i].r;
        c2_pages(r);
        if (!tag || r.kind==1 || r.kind==3 || r.kind==4 || r.kind==8) continue;
        unsigned step=r.kind==2 ? (16u<<20)/pg : r.pages;
        for (unsigned k=0;k<r.pages;k+=step) {
            unsigned last=MIN(k+step,r.pages)-1;
            c2_check(r.lo+(uint64_t)k*pg);
            if (r.kind==2) c2_check(r.lo+((uint64_t)k+last)/2*pg);
            if (last!=k) c2_check(r.lo+(uint64_t)last*pg);
        }
    }
    // Subtract registered VAs and earlier pool spans before scanning external pages.
    qsort(pools,n,sizeof *pools,c2_order);
    uint64_t through=0;
    unsigned rid=nr;
    for (unsigned i=0;i<n;i++) {
        uint64_t a=MAX(through,pools[i].lo/pg*pg),end=(pools[i].hi+pg-1)/pg*pg;
        through=MAX(through,end);
        while (a<end) {
            uint64_t next=end,after=a;
            for (unsigned j=0;j<nr;j++) {
                Range r=areas[j].r;
                if (r.lo>a) next=MIN(next,r.lo);
                else if (r.lo+r.len>a) after=MAX(after,r.lo+(uint64_t)r.pages*pg);
            }
            if (after>a) { a=after; continue; }
            Range r={++rid,9,65535,a,next-a,UINT32_MAX,(next-a)/pg,"pool.external"};
            dm_c2_table(1,&r,1,sizeof r,now_ns(),FRAME);
            c2_pages(r); a=next;
        }
    }
}

static void c2_batch(unsigned sec,uint64_t t0,uint64_t f0) {
    static unsigned listed,last;
    static uint64_t due;
    static int announced,logged;
    int ready=modules_ready && as_ready;
    unsigned nr=published,request=menu;
    uint64_t start=now_ns(),frame=FRAME;
    sample=sec; tag=request!=last ? request : 0;
    int periodic=ready && period && (start>=due || tick.walk) && !probing;
    int full=tag || periodic;
    if (full) due=start+(uint64_t)period*1000000000;
    flags=(!!tag)|(periodic<<1)|(tick.walk<<2);
    status=(!ready || layout_error)|(tick.kr ? 16:0);
    worst=missed=vm_ns=zero_ns=write_ns=0;
    unsigned first=seq+1;
    if (!seq) dm_c2_table(5,channels,C2_CHANNEL_COUNT,sizeof *channels,start,frame);
    while (listed<nr) {
        Range *r=&areas[listed++].r;
        dm_c2_table(1,r,1,sizeof *r,start,frame);
    }
    if (ready && !announced) {
        LOG("[c2] ready run=%llu ranges=%u pages=%u bits_bytes=%llu",run,nr,pages,(uint64_t)words*C2_CHANNEL_COUNT*8);
        announced=1;
    }
    dm_c2_table(2,&tick,1,sizeof tick,t0,f0);
    if (tick.walk) dm_c2_table(3,leaves,nl,sizeof *leaves,t0,f0);
    nl=0;
    pthread_mutex_lock(&event_mu);
    unsigned b=bank,count=ne,lost=drops;
    bank^=1; ne=drops=0;
    pthread_mutex_unlock(&event_mu);
    if (lost) status|=4;
    dm_c2_table(8,events[b],count,sizeof(Event),start,frame);
    uint64_t t=now_ns(),metal=0;
    if (period || tag) c2_drain(nr);
    uint64_t drain=now_ns()-t;
    if (full) c2_snapshot(nr,&metal);
    struct C2_PACK { uint32_t first,parts,full,status; uint64_t missed,lost,offset,drain,vm,metal,write,zero; }
        end={first,seq+1-first,full,status,missed,lost,written,drain,vm_ns,metal,write_ns,zero_ns};
    dm_c2_table(13,&end,1,sizeof end,start,frame);
    if (!raw) return;
    if (fflush(raw)) {
        LOG("[c2] error op=flush err=%d sample=%u",errno,sec);
        fclose(raw); raw=NULL; return;
    }
    if (full && (tag || !logged || tick.walk)) {
        LOG("[c2] snap run=%llu tag=%u sample=%u seq=%u f0=%llu f1=%llu ns=%llu max_chunk_ns=%llu missed=%llu dropped=%u status=%u",
            run,tag,sec,seq,frame,FRAME,now_ns()-start,worst,missed,lost,status);
        if (periodic) logged=1;
    }
    last=request;
}
static int c2_env(const char *key,unsigned fallback,unsigned max) {
    const char *s=getenv(key);
    if (!s) return fallback;
    char *end;
    unsigned long x=strtoul(s,&end,10);
    if (*s>='0' && *s<='9' && !*end && x<=max) return (int)x;
    LOG("[c2] error op=config err=%d sample=0 key=%s",EINVAL,key);
    return 0;
}
static void c2_config(void) {
    dm_c2_probe=c2_env("DM_C2_PROBE",0,1);
    if (!c2_env("DM_C2_TRACE",0,1)) return;
    const char *path=getenv("DM_MEMSTAT");
    if (!path || !*path) { LOG("[c2] error op=config err=%d sample=0 key=DM_MEMSTAT",EINVAL); return; }
    period=c2_env("DM_C2_PERIOD",5,300);
    pg=getpagesize(); run=now_ns();
    events[0]=calloc(8192,sizeof(Event));
    if (!events[0]) { LOG("[c2] error op=layout err=%d sample=0",errno); return; }
    events[1]=events[0]+4096;
    dm_c2_trace=1;
}
static void c2_open(const char *path,unsigned walk) {
    char *name;
    if (asprintf(&name,"%s.c2",path)<0) return;
    raw=fopen(name,"wb"); free(name);
    if (!raw) { LOG("[c2] error op=open err=%d sample=0",errno); return; }
    zero_page=malloc(pg);
    int err=pthread_set_qos_class_self_np(QOS_CLASS_UTILITY,0);
    if (err) LOG("[c2] error op=qos err=%d sample=0",err);
    struct C2_PACK { char magic[8]; uint16_t version,size; uint32_t page; uint64_t id,start; uint32_t interval,walk; }
        head={"DMC2RAW1",2,40,pg,run,now_ns(),period,walk};
    c2_write(&head,sizeof head);
    LOG("[c2] start run=%llu page=%u period=%u walk=%u probe=%d",run,pg,period,walk,dm_c2_probe);
}

void dm_memstat_sample(FILE *f, double t, id<MTLDevice> dev, int walk) {
    task_vm_info_data_t vi = {0}; mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    kern_return_t kr = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vi, &n);
    uint64_t fp = kr == KERN_SUCCESS ? vi.phys_footprint : 0;
    uint64_t avail = 0;
#if TARGET_OS_IPHONE
    avail = os_proc_available_memory();
#endif
    static uint64_t virt[NC], res[NC], bill[NC];   // kept between walks: a line without a walk repeats the last one's classes
    if (walk) {
        memset(virt, 0, sizeof virt); memset(res, 0, sizeof res); memset(bill, 0, sizeof bill);
        static uint32_t seen[1 << 16]; static uint32_t gen; gen++; if (!gen) { memset(seen, 0, sizeof seen); gen = 1; }   // Objects already counted in this sample (open addressing)
        vm_address_t a = 0; vm_size_t sz; natural_t depth = 0; vm_size_t pg = vm_page_size;
        for (;;) {
            vm_region_submap_info_data_64_t in; mach_msg_type_number_t cnt = VM_REGION_SUBMAP_INFO_COUNT_64;
            if (vm_region_recurse_64(mach_task_self(), &a, &sz, &depth, (vm_region_recurse_info_t)&in, &cnt) != KERN_SUCCESS) break;
            if (in.is_submap) { depth++; continue; }
            int c = classify(a, &in);
            if (raw) c2_leaf(a,sz,&in);
            virt[c] += sz; res[c] += (uint64_t)in.pages_resident * pg;
            if (!in.external_pager) {                             // File pages are reclaimable and do not count toward footprint
                static uint64_t key[1 << 16];                     // Key = (object id, offset within the object): the pieces of one object split apart by mprotect cover different pages and must not be merged
                uint64_t k = (uint64_t)in.object_id << 32 ^ (in.offset >> 14);
                uint32_t h = (uint32_t)((k * 0x9E3779B97F4A7C15ull) >> 48), dup = 0;
                while (seen[h] == gen) { if (key[h] == k) { dup = 1; break; } h = (h + 1) & 0xFFFF; }
                if (!dup) { seen[h] = gen; key[h] = k; bill[c] += ((uint64_t)in.pages_dirtied + in.pages_swapped_out) * pg; }
            }
            a += sz;
        }
    }
    uint64_t sum = 0; for (int c = 0; c < NC; c++) sum += bill[c];
    uint64_t metal=dev.currentAllocatedSize;
    if (raw) tick=(Tick){t*1e9,fp,vi.internal,vi.compressed,
        vi.ledger_tag_graphics_footprint+vi.ledger_tag_graphics_footprint_compressed,metal,
        TARGET_OS_IPHONE ? avail : UINT64_MAX,n>=TASK_VM_INFO_REV4_COUNT ? vi.limit_bytes_remaining : UINT64_MAX,
        kr,walk,own_hook_submission(),n>=TASK_VM_INFO_REV5_COUNT ? (unsigned)vi.decompressions : UINT32_MAX};
    fprintf(f, "%.0f\t%llu\t%llu\t%llu\t%llu\t%llu\t%lld\t%lld", t, fp >> 20, avail >> 20, (unsigned long long)(metal >> 20),
            vi.internal >> 20, vi.compressed >> 20, (vi.ledger_tag_graphics_footprint + vi.ledger_tag_graphics_footprint_compressed) >> 20,
            (long long)(vi.limit_bytes_remaining >> 20));
    for (int c = 0; c < NC; c++) fprintf(f, "\t%llu/%llu/%llu", virt[c] >> 20, res[c] >> 20, bill[c] >> 20);
    fprintf(f, "\t%llu\t%lld\n", sum >> 20, ((int64_t)fp - (int64_t)sum) >> 20);
    fflush(f);
}

typedef struct {
    char *path;
    int walk_every;
} memstat_cfg_t;

static void *memstat_thread(void *arg) {
    memstat_cfg_t *cfg = (memstat_cfg_t *)arg;
    pthread_setname_np("memstat");   // named, so DM_THRCPU and profiles show its cost
    FILE *f = fopen(cfg->path, "w");
    if (!f) { LOG("memstat: cannot open %s", cfg->path); free(cfg->path); free(cfg); return NULL; }
    LOG("memstat: regions every %d s", cfg->walk_every);
    fprintf(f, "# unit MiB; kernel accounting internal / compressed / graphics ledger / headroom to the limit; class columns = virtual/resident/charged (deduplicated per object); charged total = Σ private charged; unattributed = phys_footprint − charged total\nseconds\tphys_footprint\tavailable\tmetal_alloc\tinternal\tcompressed\tgraphics\theadroom");
    for (int c = 0; c < NC; c++) fprintf(f, "\t%s", k_cls[c]);
    fprintf(f, "\tcharged total\tunattributed\n");
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();   // The same device object as the graphics backend (the system default device singleton)
    uint64_t t0 = now_ns();
    int dump_at = dm_memstat_dump_at(getenv("DM_MEMSTAT_DUMP"));
    int dumped = 0;
    char dp[1100]; snprintf(dp, sizeof dp, "%s.regions", cfg->path);
    C2_DO(c2_open(cfg->path,cfg->walk_every));
    int walk_every = cfg->walk_every;
    free(cfg->path); free(cfg);
    for (int sec = 0;; sec++) {
        uint64_t ts=now_ns(),frame=raw ? FRAME : 0;
        double elapsed = (ts - t0) / 1e9;
        dm_memstat_sample(f, elapsed, dev, sec % walk_every == 0);
        if (!dumped && dm_memstat_should_dump(dump_at, elapsed)) {
            dumped = 1;
            if (dm_memstat_dump_regions(dp)) LOG("memstat: wrote regions to %s at %.1f s", dp, elapsed);
            else LOG("memstat: cannot write regions to %s", dp);
        }
        if (raw) c2_batch(sec,ts,frame);
        sleep(1);
    }
    return NULL;
}

static void memstat_start(void) {
    const char *p = getenv("DM_MEMSTAT");
    if (!p || !*p) return;
    char *path = NULL;
#if TARGET_OS_IPHONE
    if (*p != '/') { size_t n = strlen(getenv("HOME")) + strlen(p) + 16; path = malloc(n); if (path) snprintf(path, n, "%s/Documents/%s", getenv("HOME"), p); }   // Relative name → the container's Documents (the container path is not known before launch)
    else
#endif
    path = strdup(p);
    memstat_cfg_t *cfg = malloc(sizeof *cfg);
    if (!cfg || !path) { free(path); free(cfg); return; }
    cfg->path = path;
    cfg->walk_every = dm_memstat_walk_interval(getenv("DM_MEMSTAT_WALK"));
    pthread_t th;
    if (pthread_create(&th, NULL, memstat_thread, cfg) != 0) { free(cfg->path); free(cfg); return; }
    pthread_detach(th);
}

// ---------- Per-thread CPU: DM_THRCPU=<tsv path>[,interval in seconds (default 10)] (common to Mac / iOS; on iOS a relative name → the container's Documents) ----------
// Every interval, walk all threads of this process (task_threads), take the thread name and user + system CPU time (ns) from THREAD_EXTENDED_INFO, and difference them by thread id:
// each line is "seconds, thread id, thread name, CPU% (100 = one core)"; the last line is "seconds, -, total, CPU%". Used for heat attribution (which thread eats CPU); enable together with DM_HEAT to compare against thermal state.
#include <mach/thread_info.h>
#define THR_MAX 512
static void *thrcpu_thread(void *p) {
    char path[1024]; int iv = 10; { const char *c = strchr((const char *)p, ','); snprintf(path, sizeof path, "%.*s", c ? (int)(c - (const char *)p) : (int)strlen(p), (const char *)p); if (c) iv = atoi(c + 1); }
    FILE *f = fopen(path, "w"); if (!f) return NULL;
    fprintf(f, "seconds\tthread ID\tthread name\tCPU%%\n"); fflush(f);
    static uint64_t ids[THR_MAX], last[THR_MAX]; int n = 0; uint64_t t0 = now_ns(), tl = t0;
    for (;;) {
        sleep(iv); uint64_t t = now_ns(); double dt = (t - tl) / 1e9, tot = 0; tl = t;
        thread_act_array_t th; mach_msg_type_number_t nt = 0;
        if (task_threads(mach_task_self(), &th, &nt) != KERN_SUCCESS) continue;
        for (mach_msg_type_number_t i = 0; i < nt; i++) {
            thread_extended_info_data_t ei; mach_msg_type_number_t c1 = THREAD_EXTENDED_INFO_COUNT;
            thread_identifier_info_data_t ii; mach_msg_type_number_t c2 = THREAD_IDENTIFIER_INFO_COUNT;
            if (thread_info(th[i], THREAD_EXTENDED_INFO, (thread_info_t)&ei, &c1) == KERN_SUCCESS && thread_info(th[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&ii, &c2) == KERN_SUCCESS) {
                uint64_t cpu = ei.pth_user_time + ei.pth_system_time; int k = 0; while (k < n && ids[k] != ii.thread_id) k++;
                if (k == n && n < THR_MAX) { ids[n] = ii.thread_id; last[n] = cpu; n++; }   // New thread: only record the baseline this round
                else if (k < n) { double pct = (cpu - last[k]) / 1e9 / dt * 100; last[k] = cpu; tot += pct;
                    if (pct >= 0.5) { char gn[96]; int thr_name_of(pthread_t, char *, size_t); pthread_t pt = pthread_from_mach_thread_np(th[i]);
                        const char *nm = pt && thr_name_of(pt, gn, sizeof gn) ? gn : ei.pth_name[0] ? ei.pth_name : "-";   // Guest thread: handle + guest name; host thread: pthread name
                        fprintf(f, "%.0f\t%llu\t%s\t%.1f\n", (t - t0) / 1e9, ii.thread_id, nm, pct); } }
            }
            mach_port_deallocate(mach_task_self(), th[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)th, nt * sizeof *th);
        fprintf(f, "%.0f\t-\ttotal\t%.1f\n", (t - t0) / 1e9, tot); fflush(f);
    }
    return NULL;
}
static void thrcpu_start(void) {
    const char *p = getenv("DM_THRCPU");
    if (!p || !*p) return;
    char *spec = strdup(p);
#if TARGET_OS_IPHONE
    if (*p != '/') { size_t n = strlen(getenv("HOME")) + strlen(p) + 16; spec = malloc(n); snprintf(spec, n, "%s/Documents/%s", getenv("HOME"), p); }
#endif
    pthread_t th; pthread_create(&th, NULL, thrcpu_thread, spec); pthread_detach(th);
}
// DM_MEMSTAT and DM_THRCPU, started once by the host's loading (main.c host_preload), not by a constructor: on iOS a constructor runs before the app's main() sets what Documents/env.txt
// holds, so either switch set there did nothing (GitHub issue #1184)
void dm_diag_samplers_start(void) {
    static atomic_int once;
    if (atomic_exchange(&once, 1)) return;
    c2_config();
    memstat_start(); thrcpu_start();
}

void dm_c2_rows(unsigned id,uintptr_t a,size_t width,size_t rows,size_t pitch) {
    if (pitch==width) dm_c2_span(id,a,width*rows,width*rows);
    else for (size_t i=0;i<rows;i++) dm_c2_span(id,a+i*pitch,width,width);
}
void dm_c2_fault(uintptr_t addr,uintptr_t pc) {
    unsigned id=pc ? C2_FAULT_HOST : C2_FAULT_UNKNOWN;
    unsigned n=published;
    for (unsigned i=0;i<n;i++)
        if (pc>=areas[i].r.lo && pc<areas[i].textEnd) { id=C2_FAULT_GUEST; break; }
    dm_c2_span(id,addr,1,0);
}

// Controller thread only. This queue and set never contain a game allocation.
typedef struct {
    uint64_t id,tex,heap,used,set;
    const char *group,*step;
    int error;
} Probe;

static int probe_samples(Probe *p,id<MTLDevice> dev,const char *phase) {
    p->step=phase;
    unsigned delay=(!strcmp(phase,"unbound") || !strcmp(phase,"hold") || !strcmp(phase,"volatile")) ? 500000 : 250000;
    for (int i=0;i<5;i++) {
        if (i) usleep(delay);
        task_vm_info_data_t v={0};
        mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
        int kr=task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&v,&n);
        char avail[32]="NA",remaining[32]="NA",ledger[4][32]={"NA","NA","NA","NA"};
#if TARGET_OS_IPHONE
        snprintf(avail,sizeof avail,"%llu",(uint64_t)os_proc_available_memory());
#endif
        if (!kr && n>=TASK_VM_INFO_REV4_COUNT) snprintf(remaining,sizeof remaining,"%llu",v.limit_bytes_remaining);
        if (!kr && n>=TASK_VM_INFO_REV3_COUNT) {
            snprintf(ledger[0],32,"%lld",v.ledger_tag_graphics_footprint+v.ledger_tag_graphics_footprint_compressed);
            snprintf(ledger[1],32,"%lld",v.ledger_tag_graphics_nofootprint+v.ledger_tag_graphics_nofootprint_compressed);
            snprintf(ledger[2],32,"%lld",v.ledger_purgeable_volatile+v.ledger_purgeable_volatile_compressed);
            snprintf(ledger[3],32,"%lld",v.ledger_purgeable_nonvolatile+v.ledger_purgeable_novolatile_compressed);
        }
        LOG("[c2f] sample id=%llu group=%s phase=%s i=%d t=%llu f=%llu kr=%d fp=%llu rss=%llu internal=%llu comp=%llu "
            "graphics=%s gfree=%s purge=%s purgeNV=%s external=%llu device=%llu reusable=%llu remaining=%s metal=%lu avail=%s tex=%llu heap=%llu used=%llu set=%llu thermal=%ld",
            p->id,p->group,phase,i,now_ns(),FRAME,kr,v.phys_footprint,v.resident_size,v.internal,v.compressed,
            ledger[0],ledger[1],ledger[2],ledger[3],v.external,v.device,v.reusable,remaining,(unsigned long)dev.currentAllocatedSize,
            avail,p->tex,p->heap,p->used,p->set,(long)NSProcessInfo.processInfo.thermalState);
        if (kr) { p->error=kr; return 0; }
    }
    return 1;
}
static int probe_fill(Probe *p,id<MTLCommandQueue> q,id<MTLBuffer> src,id<MTLTexture> t,id<MTLResidencySet> set,unsigned seed) {
    @autoreleasepool {
        uint32_t *data=src.contents;
        for (size_t i=0,n=t.width*t.height;i<n;i++) {
            seed^=seed<<13; seed^=seed>>17; seed^=seed<<5;
            data[i]=seed;
        }
        p->step="command";
        id<MTLCommandBuffer> cb=[q commandBuffer];
        if (set) [cb useResidencySet:set];
        id<MTLBlitCommandEncoder> blit=[cb blitCommandEncoder];
        if (!blit) return 0;
        [blit copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:t.width*4 sourceBytesPerImage:t.width*t.height*4
                   sourceSize:MTLSizeMake(t.width,t.height,1) toTexture:t destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
        [blit endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status!=MTLCommandBufferStatusCompleted) { p->error=(int)cb.error.code; return 0; }
        return 1;
    }
}
static int probe_group(Probe *p,id<MTLCommandQueue> q,id<MTLBuffer> src,unsigned count,int placed,MTLTextureDescriptor *d,MTLHeapDescriptor *hd) {
    id<MTLDevice> dev=q.device;
    if (!probe_samples(p,dev,"base")) return 0;
    @autoreleasepool {
        p->step="alloc";
        NSMutableArray *textures=[NSMutableArray array], *heaps=[NSMutableArray array];
        id<MTLResidencySet> set=[dev newResidencySetWithDescriptor:[MTLResidencySetDescriptor new] error:NULL];
        if (!set) return 0;
        for (unsigned i=0;i<count;i++) {
            id<MTLHeap> h=placed ? [dev newHeapWithDescriptor:hd] : nil;
            id<MTLTexture> tex=placed ? [h newTextureWithDescriptor:d offset:0] : [dev newTextureWithDescriptor:d];
            if (!tex) return 0;
            if (h) { [heaps addObject:h]; p->heap+=h.size; p->used+=h.usedSize; }
            [textures addObject:tex]; p->tex+=tex.allocatedSize;
        }
        if (!probe_samples(p,dev,"alloc")) return 0;
        for (id h in heaps) [set addAllocation:h];
        for (id tex in textures) [set addAllocation:tex];
        [set commit]; p->set=set.allocatedSize;
        for (unsigned i=0;i<count;i++) if (!probe_fill(p,q,src,textures[i],set,1+i+placed*100)) return 0;
        if (!probe_samples(p,dev,"filled")) return 0;
        [set removeAllAllocations]; [set commit]; p->set=set.allocatedSize;
        if (!probe_samples(p,dev,"unbound") || !probe_samples(p,dev,"hold")) return 0;
        NSArray *targets=placed ? heaps : textures;
        int ok=1;
        for (int pass=0;pass<2;pass++) {
            MTLPurgeableState wanted=pass ? MTLPurgeableStateNonVolatile : MTLPurgeableStateVolatile;
            for (unsigned i=0;i<count;i++) {
                uint64_t ts=now_ns();
                MTLPurgeableState old=[targets[i] setPurgeableState:wanted];
                uint64_t cost=now_ns()-ts;
                LOG("[c2f] state id=%llu group=%s index=%u requested=%lu old=%lu cost=%llu",p->id,p->group,i,(unsigned long)wanted,(unsigned long)old,cost);
                if (pass ? old!=MTLPurgeableStateVolatile && old!=MTLPurgeableStateEmpty : old!=MTLPurgeableStateNonVolatile) ok=0;
            }
            if (!probe_samples(p,dev,pass ? "restored" : "volatile")) ok=0;
        }
        if (!ok) return 0;
    }
    p->tex=p->heap=p->used=p->set=0;
    return probe_samples(p,dev,"released");
}
static int probe_both(Probe *p,id<MTLDevice> dev,unsigned count) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:2048 height:2048 mipmapped:NO];
    d.storageMode=MTLStorageModePrivate; d.usage=MTLTextureUsageShaderRead;
    MTLHeapDescriptor *hd=[MTLHeapDescriptor new];
    hd.type=MTLHeapTypePlacement; hd.storageMode=MTLStorageModePrivate;
    hd.size=[dev heapTextureSizeAndAlignWithDescriptor:d].size;
#if TARGET_OS_IPHONE
    if (os_proc_available_memory()<count*hd.size+((256ull+16)<<20)) { p->step="headroom"; return -1; }
#endif
    p->step="queue";
    id<MTLCommandQueue> q=[dev newCommandQueue];
    id<MTLBuffer> src=[dev newBufferWithLength:16<<20 options:MTLResourceStorageModeShared];
    if (!q || !src) return 0;
    @autoreleasepool {
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:NO];
        d.storageMode=MTLStorageModePrivate;
        id<MTLTexture> warm=[dev newTextureWithDescriptor:d];
        if (!warm || !probe_fill(p,q,src,warm,nil,55)) return 0;
    }
    for (int placed=0;placed<2;placed++) {
        p->group=placed ? "heap" : "direct";
        int result=probe_group(p,q,src,count,placed,d,hd);
        LOG("[c2f] end id=%llu group=%s result=%s step=%s code=%d",p->id,p->group,result>0 ? "ok" : result ? "skip" : "fail",p->step,p->error);
        if (result!=1) return result;
    }
    return 1;
}
void dm_c2_run_probe(const char *args) {
    char *end;
    unsigned long mib=*args ? strtoul(args+1,&end,10) : 256;
    if ((*args && (*args!=' ' || args[1]<'0' || args[1]>'9' || *end)) || mib<32 || mib>512 || mib%32) {
        LOG("[c2f] end id=0 group=all result=fail step=args code=%d",EINVAL); return;
    }
    probing=1;
    Probe p={.id=now_ns(),.group="all",.step="device"};
    LOG("[c2f] begin id=%llu t=%llu f=%llu totalMiB=%lu countPerGroup=%lu",p.id,now_ns(),FRAME,mib,mib/32);
    int result=0;
    @autoreleasepool {
        id<MTLDevice> dev=MTLCreateSystemDefaultDevice();
        if (dev && probe_samples(&p,dev,"outer")) {
            @autoreleasepool { result=probe_both(&p,dev,(unsigned)mib/32); }
            p.group="all";
            if (result==1 && !probe_samples(&p,dev,"final")) result=0;
        }
    }
    LOG("[c2f] end id=%llu group=all result=%s step=%s code=%d",p.id,result>0 ? "ok" : result ? "skip" : "fail",p.step,p.error);
    probing=0;
}
