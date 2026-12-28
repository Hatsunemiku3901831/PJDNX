#pragma once
#import <Foundation/Foundation.h>

typedef enum { PJDLocked, PJDLibraryBusy, PJDSaveBusy } PJDLockResult;

PJDLockResult pjd_session_lock(NSString *place, NSString *documents);
void pjd_session_cancel(void);
BOOL pjd_session_publish(NSString *place, NSString *data, NSString *package, NSArray *mounted);
