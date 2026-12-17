#define _GNU_SOURCE
#include <assert.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "romfs_image.h"
enum { ENT_DIR = 0, ENT_FILE = 1, DIRMODE_DIR = 1, DIRMODE_FILE = 2 };
typedef struct {
    char name[0x301];
    uint8_t pad0[3];
    int8_t type;
    uint8_t pad1[3];
    int64_t size;
} DirectoryEntry;
typedef struct {
    char dir[1024], overlay[4096];
    romfs_img *img;
} mount_t;
#define strlcpy vfs_strlcpy
static size_t vfs_strlcpy(char *d, const char *s, size_t n) {
    size_t l = strlen(s);
    if (n) {
        size_t c = l < n - 1 ? l : n - 1;
        memcpy(d, s, c);
        d[c] = 0;
    }
    return l;
}
static void die(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    exit(1);
}
/* Linux-only shim for ordinary names; fail closed for APFS alias/xattr cases. */
static int guest_name(const char *parent, const char *physical, char *out, size_t n) {
    (void)parent;
    if (!strncmp(physical, ".dm-case-", 9)) {
        errno = ENOTSUP;
        return 0;
    }
    if (strlen(physical) >= n) {
        errno = ENAMETOOLONG;
        return 0;
    }
    strlcpy(out, physical, n);
    return 1;
}
#include "../../private/vfs/upstream.inc"
static void check(int condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "FAIL %s errno=%d\n", message, errno);
        exit(2);
    }
}
/* Compare all bytes from an image entry to the known independently exported file. */
static void cmp_image(romfs_img *m, const char *path, const char *reference) {
    int64_t k = img_find(m, path);
    check(k >= 0 && m->e[k].type, "image find");
    int fd = open(reference, O_RDONLY);
    check(fd >= 0, "open reference");
    struct stat st;
    check(fstat(fd, &st) == 0 && (uint64_t)st.st_size == m->e[k].b, "reference size");
    char a[65536], b[65536];
    uint64_t pos = 0;
    while (pos < m->e[k].b) {
        size_t n = (m->e[k].b - pos) < sizeof a ? (size_t)(m->e[k].b - pos) : sizeof a;
        check(romfs_image_read(m->fd, a, n, (off_t)(m->e[k].a + pos)) &&
                  romfs_image_read(fd, b, n, (off_t)pos) && !memcmp(a, b, n),
              "image content");
        pos += n;
    }
    close(fd);
}
static int snapshot_has(dirh_t *h, const char *name) {
    for (int64_t i = 0; i < h->nsnap; i++)
        if (!strcmp(h->snap[i].name, name))
            return 1;
    if (!h->img)
        return 0;
    return img_dir_has_name(h->img, h->img_first, h->img_count, name) &&
           !snap_has_name(h, name, strlen(name));
}
static void free_snapshot(dirh_t *h) {
    free(h->snap_sorted);
    free(h->snap);
}
static void cmp_files(const char *a, const char *b) {
    int x = open(a, O_RDONLY), y = open(b, O_RDONLY);
    check(x >= 0 && y >= 0, "open overlay files");
    struct stat sx, sy;
    check(!fstat(x, &sx) && !fstat(y, &sy) && sx.st_size == sy.st_size, "overlay size");
    char aa[65536], bb[65536];
    off_t p = 0;
    while (p < sx.st_size) {
        size_t n = (sx.st_size - p) < (off_t)sizeof aa ? (size_t)(sx.st_size - p) : sizeof aa;
        check(romfs_image_read(x, aa, n, p) && romfs_image_read(y, bb, n, p) && !memcmp(aa, bb, n),
              "overlay bytes");
        p += (off_t)n;
    }
    close(x);
    close(y);
}
/* Confirm that every manifest path is reachable both by lookup and by listing its directory. */
static void check_overlay(mount_t *mount, const char *list, int voices) {
    FILE *fp = fopen(list, "r");
    check(fp != NULL, "open manifest reference");
    char path[512], resolved[1024], parent[512] = {0};
    unsigned long long bytes;
    int count = 0, alts = 0, new_dir_files = 0;
    dirh_t h = {0};
    while (fscanf(fp, "%llu\t%511s", &bytes, path) == 2) {
        struct stat st;
        check(rom_overlay_path(mount, path, resolved, sizeof resolved), "overlay lookup");
        check(stat(resolved, &st) == 0 && (unsigned long long)st.st_size == bytes, "overlay length");
        char *file = strrchr(path, '/');
        check(file && file != path, "rooted manifest reference");
        *file++ = 0;
        if (strcmp(parent, path)) {
            if (count) free_snapshot(&h);
            h = (dirh_t){0};
            strlcpy(parent, path, sizeof parent);
            check(dir_snapshot(&h, mount, parent) == 0, "overlay parent snapshot");
        }
        /* snap_sorted is a de-duplication index, allocated only if the image
         * contains the same parent. The overlay entries live in snap in both cases. */
        int matches = 0;
        for (int64_t j = 0; j < h.nsnap; ++j) {
            const DirectoryEntry *entry = &h.snap[j];
            if (strcmp(entry->name, file)) continue;
            check(entry->type == ENT_FILE && entry->size == st.st_size, "overlay snapshot type/length");
            ++matches;
        }
        if (matches != 1) {
            fprintf(stderr, "FAIL overlay snapshot matches=%d: %s/%s\n", matches, parent, file);
            exit(2);
        }
        if (h.img) check(snap_has_name(&h, file, strlen(file)), "overlay de-duplication index");
        else ++new_dir_files;
        unsigned pv_id = 0;
        if (sscanf(file, "pv_%u", &pv_id)==1 && pv_id<800 && strstr(file,".ogg")) {
            char source[640];
            snprintf(source, sizeof source, "private/MOD/ready/assets/eden-core-voices%s/%s",
                     voices==10 ? "-full" : "", file);
            cmp_files(resolved, source);
            alts++;
        }
        count++;
    }
    check(feof(fp) && count > 0 && alts == voices, "invalid manifest or Core variants");
    free_snapshot(&h);
    fclose(fp);
    printf("resolved=%d CoreOGG=%d files_in_new_dirs=%d ", count, alts, new_dir_files);
}
int main(int argc, char **argv) {
    if (argc == 2) {
        romfs_img *x = romfs_image_open(argv[1]);
        check(x != NULL, "validate image");
        printf("image entries=%llu damaged=%llu\n", (unsigned long long)x->n,
               (unsigned long long)x->damaged);
        romfs_image_close(x);
        return 0;
    }
    check(argc == 9, "usage: main.img overlay aoc1.img base-root dlc-root movie manifest variant");
    romfs_img *m = romfs_image_open(argv[1]);
    check(m != NULL, "open base image");
    mount_t mount = {0};
    mount.img = m;
    strlcpy(mount.overlay, argv[2], sizeof mount.overlay);
    int voices = !strcmp(argv[8],"ensemble") ? 10 :
                 (!strcmp(argv[8],"eden") || !strcmp(argv[8],"integrated")) ? 2 : 0;
    check_overlay(&mount, argv[7], voices);
    char ref[2048], resolved[1024];
    const char *base = "/rom_switch/rom/script/pv_030_easy.dsc";
    snprintf(ref, sizeof ref, "%s%s", argv[4], base);
    cmp_image(m, base, ref);
    check(!rom_overlay_path(&mount, base, resolved, sizeof resolved), "base fallback expected");
    const char *newfile = "/rom_switch/rom/script/pv_900_easy.dsc";
    check(img_find(m, newfile) < 0, "new file absent in base");
    check(rom_overlay_path(&mount, newfile, resolved, sizeof resolved), "new file overlay");
    snprintf(ref, sizeof ref, "%s%s", argv[2], newfile);
    check(!strcmp(ref, resolved), "new path matches");
    const char *movie = "/rom_switch/rom/movie/pv_900.mp4";
    check(rom_overlay_path(&mount, movie, resolved, sizeof resolved), "movie overlay");
    cmp_files(resolved, argv[6]);
    const char *pv = "/rom_switch/rom/pv_db.txt";
    check(img_find(m, pv) >= 0 && rom_overlay_path(&mount, pv, resolved, sizeof resolved),
          "PV database overridden");
    snprintf(ref, sizeof ref, "%s%s", argv[2], pv);
    check(!strcmp(ref, resolved), "PV override matches");
    FILE *fp = fopen(resolved, "rb");
    check(fp != NULL, "read PV override");
    check(fseek(fp, 0, SEEK_END) == 0, "seek PV");
    long size = ftell(fp);
    check(size > 0 && fseek(fp, 0, SEEK_SET) == 0, "PV size");
    char *text = malloc((size_t)size + 1);
    check(text != NULL, "PV allocation");
    check(fread(text, 1, (size_t)size, fp) == (size_t)size, "PV bytes");
    text[size] = 0;
    fclose(fp);
    check(strstr(text, "pv_030.") && strstr(text, "pv_900.") && strstr(text, "pv_901."),
          "PV database contains original and additions");
    free(text);
    dirh_t h = {0};
    check(dir_snapshot(&h, &mount, "/rom_switch/rom/script") == 0, "directory snapshot");
    check(snapshot_has(&h, "pv_030_easy.dsc") && snapshot_has(&h, "pv_900_easy.dsc") &&
              snapshot_has(&h, "pv_901_easy.dsc"),
          "merged directory listing");
    h.mode = DIRMODE_FILE | DIRMODE_DIR;
    DirectoryEntry page[7];
    int old = 0, added = 0, total = 0;
    int64_t count;
    while ((count = upstream_read(&h, page, 7)) > 0) {
        for (int64_t i = 0; i < count; i++) {
            total++;
            old += !strcmp(page[i].name, "pv_030_easy.dsc");
            added += !strcmp(page[i].name, "pv_900_easy.dsc");
        }
    }
    check(old == 1 && added == 1 && total == (int)(h.nsnap + h.img_count), "paged directory traversal");
    printf("base entries=%llu damaged=%llu overlay_entries=%lld image_children=%llu\n",
           (unsigned long long)m->n, (unsigned long long)m->damaged, (long long)h.nsnap,
           (unsigned long long)h.img_count);
    free_snapshot(&h);
    dirh_t rootdir = {0};
    check(dir_snapshot(&rootdir, &mount, "/rom_switch/rom") == 0, "PV directory snapshot");
    rootdir.mode = DIRMODE_FILE | DIRMODE_DIR;
    int pvcount = 0;
    int64_t got;
    while ((got = upstream_read(&rootdir, page, 7)) > 0)
        for (int64_t i = 0; i < got; i++)
            pvcount += !strcmp(page[i].name, "pv_db.txt");
    check(pvcount == 1, "overlay hides duplicate base directory entry");
    free_snapshot(&rootdir);
    romfs_img *dlc = romfs_image_open(argv[3]);
    check(dlc != NULL, "open DLC image");
    const char *dp = "/rom_switch_dlc/privilege/rom/privilege_pv_db.txt";
    snprintf(ref, sizeof ref, "%s%s", argv[5], dp);
    cmp_image(dlc, dp, ref);
    printf("DLC1 entries=%llu damaged=%llu: base fallback bytes match\n", (unsigned long long)dlc->n,
           (unsigned long long)dlc->damaged);
    romfs_image_close(dlc);
    romfs_image_close(m);
    return 0;
}
