#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>

bool pjd_boot(NSString *doc, NSString *bundle);

bool pjd_measure_ensemble(const char *manifest) {
    return true;
}

NSString *pjd_modkit_version(void) {
    return @"fixture";
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (!pjd_boot(@(argv[1]), @(argv[2]))) {
            fprintf(stderr, "boot rejected\n");
            return 1;
        }
        const char *keys[] = {"DM_ROMFS_OVERLAY", "PJD_DEVICE_LAYER", "PJD_DEVICE_SCENES",
                              "PJD_DEVICE_COSTUMES", "PJD_DEVICE_RESOURCES"};
        for (size_t i = 0; i < sizeof keys / sizeof *keys; ++i)
            printf("%s=%s\n", keys[i], getenv(keys[i]) ?: "(null)");
        return 0;
    }
}
