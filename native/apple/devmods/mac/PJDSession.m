#import "PJDSession.h"
#include "save_sync.h"
#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

static int library = -1;
static uint64_t saveToken;

PJDLockResult pjd_session_lock(NSString *place, NSString *documents) {
    NSString *path = [place stringByAppendingPathComponent:@"library.lock"];
    library = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    if (library < 0 || flock(library, LOCK_EX | LOCK_NB)) return PJDLibraryBusy;
    NSString *save = [documents stringByAppendingPathComponent:@"save"];
    if (save_store_acquire_temp(save.fileSystemRepresentation, &saveToken) != SS_LOCK_OK) return PJDSaveBusy;
    return PJDLocked;
}

static void releaseLibrary(void) {
    close(library);
    library = -1;
}

void pjd_session_cancel(void) {
    if (library < 0) return;
    save_store_release(saveToken);
    saveToken = 0;
    releaseLibrary();
}

BOOL pjd_session_publish(NSString *place, NSString *data, NSString *package, NSArray *mounted) {
    NSString *path = [place stringByAppendingPathComponent:@"running.json"];
    NSDictionary *running = @{@"package": package, @"data": data, @"mounted": mounted};
    NSData *json = [NSJSONSerialization dataWithJSONObject:running options:0 error:nil];
    if (![json writeToFile:path atomically:YES]) return NO;
    // Keep the save lock until the host promotes it on first mount.
    releaseLibrary();
    return YES;
}
