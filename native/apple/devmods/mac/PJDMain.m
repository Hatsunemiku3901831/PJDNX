#import <Cocoa/Cocoa.h>
#include <unistd.h>
#include "PJDMac.h"
#include "PJDMacKeys.h"
#include "PJDMacEnvironment.h"
#include "PJDSession.h"

int dm_main(int argc, char **argv);

static int originalError = -1;
static BOOL testing;
static NSString *appName;
static NSString *contents;

static BOOL alert(NSString *title, NSString *body, NSString *first, NSString *second) {
    pjd_session_cancel();
    if (testing) {
        dprintf(originalError, "%s\n", title.UTF8String);
        if (body) dprintf(originalError, "%s\n", body.UTF8String);
        return YES;
    }
    [NSApplication sharedApplication];
    NSAlert *box = [NSAlert new];
    box.messageText = title;
    if (body) box.informativeText = body;
    [box addButtonWithTitle:first];
    if (second) [box addButtonWithTitle:second];
    return box.runModal == NSAlertFirstButtonReturn;
}

void pjd_open_manager(void) {
    NSString *path = [contents stringByAppendingFormat:@"/Helpers/%@ 管理器.app", appName];
    if (testing) {
        dprintf(originalError, "要打开管理器\n");
        return;
    }
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
}

static NSString *findData(NSString *place) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *location = [place stringByAppendingPathComponent:@"location"];
    NSString *data = [place stringByAppendingPathComponent:@"Data"];
    BOOL moved = [fm fileExistsAtPath:location];
    if (moved) {
        NSString *line = [NSString stringWithContentsOfFile:location encoding:NSUTF8StringEncoding error:nil];
        data = [line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
    }
    NSString *documents = [data stringByAppendingPathComponent:@"Documents"];
    if ((!moved || [fm isReadableFileAtPath:data]) &&
        [fm createDirectoryAtPath:documents withIntermediateDirectories:YES attributes:nil error:nil])
        return data;
    NSString *body = [NSString stringWithFormat:@"数据放在“%@”，现在读不到。是外接盘的话，插上再开。", data];
    if (!alert(@"找不到游戏数据", body, @"退出", @"打开管理器")) pjd_open_manager();
    return nil;
}

static BOOL lockSession(NSString *place, NSString *documents) {
    PJDLockResult lock = pjd_session_lock(place, documents);
    if (lock == PJDLocked) return YES;
    if (lock == PJDLibraryBusy) {
        if (alert(@"管理器正在更新", @"等它做完再开游戏。", @"打开管理器", @"退出") && !testing)
            pjd_open_manager();
    } else {
        alert(@"游戏已经开着", nil, @"好", nil);
    }
    return NO;
}

static void startLog(NSString *place, NSString *documents) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *log = [documents stringByAppendingPathComponent:@"log.txt"];
    NSString *previous = [documents stringByAppendingPathComponent:@"log.prev.txt"];
    rename(log.fileSystemRepresentation, previous.fileSystemRepresentation);
    freopen(log.fileSystemRepresentation, "w", stderr);
    [fm removeItemAtPath:[place stringByAppendingPathComponent:@"events.ndjson"] error:nil];
    for (NSString *name in @[@"temp", @"save-backups", @"pso_archive"]) {
        NSURL *url = [NSURL fileURLWithPath:[documents stringByAppendingPathComponent:name]];
        [fm createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:nil];
        [url setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
    }
}

static NSDictionary *bootPlan(NSString *data, NSString *package) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:[contents stringByAppendingPathComponent:@"Helpers/pjdmod"]];
    task.arguments = @[@"game-boot"];
    task.environment = @{@"PJD_PACKAGE": package};
    NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
    task.standardInput = input;
    task.standardOutput = output;
    if (![task launchAndReturnError:nil]) return nil;
    NSData *request = [NSJSONSerialization dataWithJSONObject:@{@"home": data} options:0 error:nil];
    [input.fileHandleForWriting writeData:request];
    [input.fileHandleForWriting closeFile];
    NSData *reply = output.fileHandleForReading.readDataToEndOfFile;
    [task waitUntilExit];
    if (task.terminationStatus) return nil;
    return [NSJSONSerialization JSONObjectWithData:reply options:0 error:nil];
}

static BOOL enoughSpace(void) {
    const char *path = getenv("DM_GUEST_FILE_DIR");
    NSURL *disk = [NSURL fileURLWithPath:path ? @(path) : NSTemporaryDirectory()];
    NSNumber *ordinary, *purgeable;
    [disk getResourceValue:&ordinary forKey:NSURLVolumeAvailableCapacityKey error:nil];
    [disk getResourceValue:&purgeable forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
    long long bytes = MAX(ordinary.longLongValue, purgeable.longLongValue);
    if (bytes >= (10LL << 30)) return YES;
    NSString *left = bytes >= 1e9 ? [NSString stringWithFormat:@"%.1f GB", bytes / 1e9]
                                  : [NSString stringWithFormat:@"%.0f MB", bytes / 1e6];
    alert(@"启动盘放不下", [NSString stringWithFormat:
        @"开游戏要 10.7 GB 的临时地方，现在只剩 %@。先腾出一些再开。", left], @"好", nil);
    return NO;
}

// The manager decodes the same file strictly, so a number is no switch here either.
static BOOL validSettings(NSDictionary *settings) {
    for (NSString *name in @[@"fullscreen", @"metalfx", @"display120", @"overlay"]) {
        id value = settings[name];
        if (value && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()) return NO;
    }
    for (NSString *name in @[@"gameHz", @"stageHz"]) {
        id value = settings[name];
        if (value && ![@[@60, @120] containsObject:value]) return NO;
    }
    id items = settings[@"overlayItems"];
    NSSet *known = [NSSet setWithObjects:@"fps", @"memory", @"cpu", @"gpu", nil];
    if (items && !([items isKindOfClass:NSArray.class] && [[NSSet setWithArray:items] isSubsetOfSet:known])) return NO;
    id folder = settings[@"screenshots"];
    return !folder || [folder isKindOfClass:NSString.class];
}

static BOOL configure(NSString *place, NSString *documents, NSString *code, NSDictionary *built, NSDictionary *plan) {
    NSString *path = [place stringByAppendingPathComponent:@"settings.json"];
    NSDictionary *settings = nil;
    if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
        NSError *error;
        NSData *json = [NSData dataWithContentsOfFile:path options:0 error:&error];
        settings = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:&error] : nil;
        if (![settings isKindOfClass:NSDictionary.class]) {
            alert(path, error.localizedDescription, @"好", nil);
            return NO;
        }
    }
    NSString *problem = validSettings(settings) ? pjd_configure_keys(settings[@"keys"]) : @"设置格式不对。";
    if (problem) {
        alert(path, problem, @"好", nil);
        return NO;
    }
    for (NSString *k in NSProcessInfo.processInfo.environment) {
        if ([k hasPrefix:@"DM_AOC_OVERLAY_"] || [k hasPrefix:@"DM_CHEATS"] ||
            [k hasPrefix:@"DM_ROMFS"] || [k hasPrefix:@"DM_SAVE"] || [k hasPrefix:@"DM_NETWORK"])
            unsetenv(k.UTF8String);
    }
    NSMutableDictionary *env = built.mutableCopy;
    env[@"DM_MSL_DIR"] = [contents stringByAppendingPathComponent:@"Resources/msl"];
    env[@"DM_NVN_SHMAP"] = [code stringByAppendingPathComponent:@"shader_map.tsv"];
    env[@"DM_SAVE"] = [documents stringByAppendingPathComponent:@"save"];
    env[@"DM_EVENTS"] = [place stringByAppendingPathComponent:@"events.ndjson"];
    env[@"DM_TEMP"] = [documents stringByAppendingPathComponent:@"temp"];
    env[@"DM_SDCARD"] = [documents stringByAppendingPathComponent:@"sdmc"];
    env[@"DM_SYSTEM_DIR"] = [documents stringByAppendingPathComponent:@"system"];
    env[@"DM_FULLSCREEN"] = [settings[@"fullscreen"] boolValue] ? @"1" : @"0";
    env[@"DM_ALBUM_DIR"] = settings[@"screenshots"] ?:
        [NSHomeDirectory() stringByAppendingFormat:@"/Pictures/%@", appName];
    env[@"DM_PAUSE_ON_FOCUS_LOSS"] = @"1";
    if ([settings[@"metalfx"] boolValue]) env[@"DM_PRESENT_UPSCALE"] = @"metalfx";
    else unsetenv("DM_PRESENT_UPSCALE");
    NSNumber *game = settings[@"gameHz"] ?: @120, *stage = settings[@"stageHz"] ?: @120;
    env[@"DM_PRESENT_HZ"] = game.stringValue;
    if (MIN(game.intValue, stage.intValue) == 60) env[@"PJD_STAGE_HZ"] = @"60";
    else unsetenv("PJD_STAGE_HZ");
    NSArray *shown = settings[@"overlayItems"] ?: @[@"fps"];
    if ([settings[@"overlay"] boolValue] && shown.count) env[@"PJD_OVERLAY"] = [shown componentsJoinedByString:@","];
    else unsetenv("PJD_OVERLAY");
    if ([settings[@"display120"] boolValue]) unsetenv("DM_SCREEN_MATCH");
    else env[@"DM_SCREEN_MATCH"] = @"0";
    if (testing) {
        unsetenv("DM_WINDOW");
        unsetenv("DM_AUDIO");
    } else {
        env[@"DM_WINDOW"] = env[@"DM_AUDIO"] = @"1";
    }
    [env addEntriesFromDictionary:plan[@"environment"]];
    for (NSString *key in env) setenv(key.UTF8String, [env[key] UTF8String], 1);
    return YES;
}

static void logEnvironment(void) {
    extern char **environ;
    NSMutableArray *names = [NSMutableArray array];
    for (char **p = environ; *p; ++p) {
        if (!strncmp(*p, "DM_", 3) || !strncmp(*p, "PJD_", 4))
            [names addObject:[@(*p) componentsSeparatedByString:@"="].firstObject];
    }
    for (NSString *key in [names sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *value = [@(getenv(key.UTF8String)) stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
        fprintf(stderr, "%s=%s\n", key.UTF8String, value.UTF8String);
    }
}

int main(int argc, char **argv) {
    if (argc > 1 || getenv("DM_PSO_PREBUILD")) return dm_main(argc, argv);
    @autoreleasepool {
        NSBundle *bundle = NSBundle.mainBundle;
        appName = [bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"];
        contents = bundle.resourcePath.stringByDeletingLastPathComponent;
        const char *home = getenv("PJD_HOME");
        testing = home != NULL;
        if (testing) originalError = dup(STDERR_FILENO);
        if (!testing && (NSEvent.modifierFlags & NSEventModifierFlagOption)) {
            pjd_open_manager();
            return 0;
        }
        NSString *place = testing ? @(home) : [NSHomeDirectory() stringByAppendingFormat:
            @"/Library/Application Support/%@", bundle.bundleIdentifier];
        NSString *data = findData(place);
        if (!data) return 3;
        NSString *documents = [data stringByAppendingPathComponent:@"Documents"];
        NSDictionary *built = builtEnvironment();
        NSDictionary *plan;
        BOOL confirmed = NO;
        for (;;) {
            if (!lockSession(place, documents)) return 3;
            if (!confirmed) startLog(place, documents);
            plan = bootPlan(data, built[@"PJD_PACKAGE"]);
            if (!plan) return 3;
            if (![plan[@"state"] isEqual:@"ready"]) {
                pjd_session_cancel();
                pjd_open_manager();
                return 3;
            }
            if (confirmed || plan[@"message"] == NSNull.null) break;
            if (!alert(@"这次没带 MOD", plan[@"message"], @"照开", @"打开管理器")) {
                pjd_open_manager();
                return 3;
            }
            confirmed = YES;
        }
        if (!enoughSpace()) return 3;
        NSString *code = [bundle.resourcePath stringByAppendingPathComponent:@"dm"];
        if (!configure(place, documents, code, built, plan)) return 3;
        logEnvironment();
        if (!pjd_session_publish(place, data, built[@"PJD_PACKAGE"], plan[@"mounted"])) return 3;
        char *args[] = {argv[0], (char *)code.fileSystemRepresentation, NULL};
        return dm_main(2, args);
    }
}
