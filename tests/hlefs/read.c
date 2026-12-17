// Read-only host API test. Exercise the same C functions called by the guest ABI.
#include "wsl.h"
#include <openssl/evp.h>
#include "fs.inc"

#define CHECK(expr, path) do { if (!(expr)) die("%s: %s", path, #expr); } while (0)
static unsigned char block[1024 * 1024];
static EVP_MD_CTX *ctx;

static void verify_file(const char *path, int64_t expected) {
    uint64_t handle;
    int64_t length;
    CHECK(h_fs_OpenFile(&handle, path, MODE_READ) == RES_OK, path);
    CHECK(handle && !(handle & 15), path);
    CHECK(h_fs_GetFileSize(&length, handle) == RES_OK && length == expected, path);
    uint64_t raw = FH_IN(handle);
    CHECK(!VF_H(raw), path);
    const char *source = IMG_H(raw) ? "image" : "overlay";
    CHECK(EVP_DigestInit_ex(ctx, EVP_sha256(), NULL), path);
    for (int64_t offset = 0; offset < length;) {
        size_t amount = length - offset;
        if (amount > sizeof block) amount = sizeof block;
        CHECK(h_fs_ReadFileExact(handle, offset, block, amount) == RES_OK, path);
        CHECK(EVP_DigestUpdate(ctx, block, amount), path);
        offset += amount;
    }
    size_t got = 1;
    CHECK(h_fs_ReadFile(&got, handle, length, block, 1) == RES_OK && !got, path);
    h_fs_CloseFile(handle);
    unsigned char hash[32];
    CHECK(EVP_DigestFinal_ex(ctx, hash, NULL), path);
    printf("%s\t%" PRId64 "\t", source, length);
    for (int i = 0; i < 32; i++) printf("%02x", hash[i]);
    printf("\t%s\n", path);
}

static void walk(const char *path) {
    uint64_t handle;
    int64_t count, items = 0, n;
    DirectoryEntry page[17];
    CHECK(h_fs_OpenDirectory(&handle, path, DIRMODE_DIR | DIRMODE_FILE) == RES_OK, path);
    CHECK(h_fs_DirCount(&count, handle) == RES_OK, path);
    do {
        CHECK(h_fs_ReadDirectory(&n, page, handle, 17) == RES_OK, path);
        for (int64_t k = 0; k < n; ++k) {
            char child[1024];
            const char *slash = path[strlen(path) - 1] == '/' ? "" : "/";
            CHECK(snprintf(child, sizeof child, "%s%s%s", path, slash, page[k].name) < (int)sizeof child, path);
            int32_t type;
            CHECK(h_fs_GetEntryType(&type, child) == RES_OK && type == page[k].type, child);
            if (type == ENT_DIR) walk(child);
            else verify_file(child, page[k].size);
        }
        items += n;
    } while (n);
    CHECK(items == count, path);
    CHECK(h_fs_DirCount(&n, handle) == RES_OK && n == count, path);
    h_fs_CloseDirectory(handle);
    printf("dir\t%" PRId64 "\t-\t%s\n", items, path);
}

int main(int argc, char **argv) {
    ctx = EVP_MD_CTX_new();
    CHECK(ctx != NULL, "SHA-256");
    CHECK(h_fs_MountRom1("rom") == RES_OK && h_fs_IsMounted("rom"), "rom");
    char label[32], root[40];
    for (int i = 1; i < argc; ++i) {
        int index = atoi(argv[i]);
        size_t cache;
        snprintf(label, sizeof label, "aoc%d", index);
        CHECK(h_fs_QueryAocCache(&cache, index) == RES_OK && cache, label);
        CHECK(h_fs_MountAoc(label, index, NULL, 0) == RES_OK && h_fs_IsMounted(label), label);
    }
    // Verify all mounts coexist, even while the longest base directory is enumerated.
    walk("rom:/");
    for (int i = 1; i < argc; ++i) {
        snprintf(label, sizeof label, "aoc%d", atoi(argv[i]));
        snprintf(root, sizeof root, "%s:/", label);
        walk(root);
        h_fs_Unmount(label);
        CHECK(!h_fs_IsMounted(label), label);
    }
    EVP_MD_CTX_free(ctx);
    return ferror(stdout) || fflush(stdout);
}
