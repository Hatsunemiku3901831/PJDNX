#import "PJDLayer.h"
#include <stdio.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *reason;
        NSDictionary<NSString *, NSString *> *layers = pjd_device_layers(@(argv[1]), @(argv[2]), &reason);
        if (reason) printf("rejected %s\n", reason.UTF8String);
        else if (!layers.count) puts("none");
        else for (NSString *key in @[@"layer", @"scenes", @"costumes", @"resources"]) {
            if (layers[key]) printf("%s %s\n", key.UTF8String, layers[key].UTF8String);
        }
        return 0;
    }
}
