#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
bool pjd_boot(NSString *, NSString *);
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        bool ok = pjd_boot(@(argv[1]), @(argv[2]));
        if (!ok) { fprintf(stderr, "boot rejected\n"); return 1; }
        const char *keys[] = {"PJD_OBJECT", "PJD_MAIN_BUILD", "PJD_MANIFEST", "DM_LANG", "DM_NETWORK",
            "DM_ROMFS_OVERLAY", "DM_AOC_DIR", "PJD_EXTENSION_DB", "DM_PRESENT_LINK", "DM_PRESENT_HZ",
            "DM_PRESENT_INTERVAL", "DM_PRESENT_FIFO", "DM_FPS_TARGET", "DM_FRAMEGEN", "DM_ENV_FILE_KEYS"};
        for (size_t i = 0; i < sizeof keys / sizeof *keys; i++)
            printf("%s=%s\n", keys[i], getenv(keys[i]) ?: "(null)");
        return 0;
    }
}
