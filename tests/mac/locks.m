#import "PJDSession.h"
#include "save_sync.h"
#include <assert.h>
#include <stdio.h>

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *place = @(argv[1]);
        NSString *documents = [place stringByAppendingPathComponent:@"Data/Documents"];
        assert(pjd_session_lock(place, documents) == PJDLocked);
        pjd_session_cancel();
        puts("released");
        fflush(stdout);
        getchar();

        assert(pjd_session_lock(place, documents) == PJDLocked);
        NSString *save = [documents stringByAppendingPathComponent:@"save"];
        assert(save_store_acquire(save.fileSystemRepresentation) == SS_LOCK_OK);
        pjd_session_cancel();
        puts("mounted");
        fflush(stdout);
        getchar();
    }
}
