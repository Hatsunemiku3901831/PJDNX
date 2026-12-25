#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

bool pjd_boot(void);

NSString *pjd_modkit_version(void) {
    printf("modkit %s\n", getenv("PJD_PACKAGE"));
    return @"fixture";
}

void pjd_measure_ensemble(void) {
    puts("measure");
}

bool pjd_device_boot(void) {
    puts("device");
    return getenv("FIXTURE_READY") != NULL;
}

int main(void) {
    @autoreleasepool {
        printf("ready %d\n", pjd_boot());
        const char *keys[] = {"DM_ROMFS_OVERLAY", "DM_SAVE", "DM_CHEATS", "DM_NETWORK", "DM_USER", "DM_LANG"};
        for (size_t i = 0; i < sizeof keys / sizeof *keys; ++i)
            printf("%s=%s\n", keys[i], getenv(keys[i]) ?: "(null)");
        return 0;
    }
}
