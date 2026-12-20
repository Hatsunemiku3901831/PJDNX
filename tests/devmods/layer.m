#import "PJDLayer.h"
#include <stdio.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *reason;
        NSString *layer = pjd_device_layer(@(argv[1]), @(argv[2]), &reason);
        if (layer) printf("layer %s\n", layer.UTF8String);
        else if (reason) printf("rejected %s\n", reason.UTF8String);
        else puts("none");
        return 0;
    }
}
