// The hash below is generated alongside the fixed, signed bundle on the build machine.
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include "PJDBuild.h"
#if PJD_DEVMODS
#import "PJDLayer.h"
#endif
#if PJD_ENSEMBLE
extern bool pjd_measure_ensemble(const char *manifest);
#elif !defined(PJD_ENSEMBLE)
// Only the legacy portable kit includes the standalone score API.
#include "scores.h"
static sqlite3 *scores;
#endif

static NSString *fileHash(NSString *path) {
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    if (!stream) return nil;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t block[32768], hash[CC_SHA256_DIGEST_LENGTH];
    [stream open];
    NSInteger n;
    while ((n = [stream read:block maxLength:sizeof block]) > 0)
        CC_SHA256_Update(&ctx, block, (CC_LONG)n);
    [stream close];
    if (n < 0) return nil;
    CC_SHA256_Final(hash, &ctx);
    NSMutableString *result = [NSMutableString stringWithCapacity:sizeof(hash) * 2];
    for (size_t i = 0; i < sizeof hash; ++i) [result appendFormat:@"%02x", hash[i]];
    return result;
}

static bool fixedFiles(NSString *root) {
    NSString *file = [root stringByAppendingPathComponent:@"manifest.json"];
    NSString *manifest = fileHash(file);
    if (![manifest isEqualToString:@PJD_MANIFEST_SHA]) return false;
#if PJD_ENSEMBLE
    if (!pjd_measure_ensemble(manifest.UTF8String)) return false;
#endif
    NSData *data = [NSData dataWithContentsOfFile:file];
    id doc = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![doc isKindOfClass:NSDictionary.class] || ![doc[@"format"] isEqual:@"a1-fixed/1"] ||
        ![doc[@"target"][@"title"] isEqual:@"0100F3100DA46000"] ||
        ![doc[@"purpose"] isEqual:@PJD_PURPOSE]) return false;
    NSDictionary *files = doc[@"files"];
    if (![files isKindOfClass:NSDictionary.class]) return false;
    NSMutableSet *expected = [NSMutableSet setWithArray:files.allKeys];
    [expected addObject:@"manifest.json"];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDirectoryEnumerator *walk = [fm enumeratorAtPath:root];
    for (NSString *name in walk) {
        NSString *path = [root stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if ([attrs[NSFileType] isEqual:NSFileTypeDirectory]) continue;
        if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || ![expected containsObject:name])
            return false;
        [expected removeObject:name];
        if ([name isEqual:@"manifest.json"]) continue;
        if (![attrs[NSFileSize] isEqual:files[name][@"bytes"]] ||
            ![fileHash(path) isEqualToString:files[name][@"sha256"]]) {
            fprintf(stderr, "[RED] A1: invalid file %s\n", name.UTF8String);
            return false;
        }
    }
    return expected.count == 0;
}

bool pjd_boot(NSString *doc, NSString *bundle) {
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = [bundle stringByAppendingPathComponent:@"MOD"];
    NSString *aoc = [bundle stringByAppendingPathComponent:@"aoc"];
    NSArray *dlc = [fm contentsOfDirectoryAtPath:aoc error:nil];
    if (![[NSSet setWithArray:dlc] isEqualToSet:
        [NSSet setWithArray:[@PJD_AOC_FILES componentsSeparatedByString:@" "]]] ||
        [fm fileExistsAtPath:[bundle stringByAppendingPathComponent:@"mods"]] ||
        [NSBundle.mainBundle objectForInfoDictionaryKey:@"DMPrewarmUploadURL"] ||
        !fixedFiles(root)) return false;

    // Use only the bundle. No environment file, PC package enumeration or Documents overlay.
    NSArray *keys = NSProcessInfo.processInfo.environment.allKeys;
    for (NSString *k in keys) {
        if ([k hasPrefix:@"DM_AOC_OVERLAY_"] || [k hasPrefix:@"DM_CHEATS"] ||
            [k hasPrefix:@"DM_ROMFS"] || [k hasPrefix:@"DM_SAVE"] || [k hasPrefix:@"DM_NETWORK"])
            unsetenv(k.UTF8String);
    }
#if PJD_ENSEMBLE
    if (PJD_SET_ENV) return false;
    fprintf(stderr, "PJDIOS: function mods %s, Metal link=%s renderCap=%s FIFO=%s framegen=" PJD_DM_FRAMEGEN "\n",
            PJD_FUNCTION_MODS, PJD_DM_PRESENT_LINK, PJD_DM_PRESENT_HZ, PJD_DM_PRESENT_FIFO);
    if (setenv("DM_GAME_MENU_TEXT", "游戏设置\n手柄布局\n点按\n由 env.txt 设置\n截图\n触控设置", 1) ||
#else
    if (setenv("DM_GAME_MENU_TEXT", "更多设置请见启动界面\n手柄布局\n点按\n由 env.txt 设置\n截图\n触控设置", 1) ||
#endif
        setenv("DM_CTRL_PROMPT_TEXT", "需要 {min} 位玩家\n请按下每个手柄上的任意按键加入。\n玩家：{joined} / {min}\n完成\n取消", 1)) return false;
    const char *fixedKeys = "DM_LANG DM_NETWORK DM_LAUNCHER"
#if PJD_ENSEMBLE
        " " PJD_ENV_KEYS
#endif
        ;
    NSString *language = [NSBundle.mainBundle objectForInfoDictionaryKey:@"DMLanguage"];
    if (!language.length || setenv("DM_AOC_DIR", aoc.fileSystemRepresentation, 1) ||
        setenv("DM_LAUNCHER", "0", 1) || setenv("DM_SAVED_CHOICES", "0", 1) ||
        setenv("DM_LANG", language.UTF8String, 1) || setenv("DM_NETWORK", "off", 1) ||
        setenv("DM_ENV_FILE_KEYS", fixedKeys, 1)) return false;
    // Fixed builds are single-user. Keep the original save and the extra
    // records in the same user's sandbox, even if a launcher was used before.
    if (setenv("DM_USER", "1", 1)) return false;
    if (PJD_HAS_MOD) {
        NSString *rom = [root stringByAppendingPathComponent:@"romfs"];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:rom isDirectory:&isDir] || !isDir ||
            setenv("DM_ROMFS_OVERLAY", rom.fileSystemRepresentation, 1)) return false;
#if PJD_EXTENSION || !defined(PJD_ENSEMBLE)
        NSURL *support = [fm URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                          appropriateForURL:nil create:YES error:nil];
        if (!support) return false;
#endif
#if PJD_DEVMODS
        if (setenv("PJD_PACKAGE", PJD_PACKAGE, 1)) return false;
        extern NSString *pjd_modkit_version(void); fprintf(stderr, "PJDIOS: modkit %s\n", pjd_modkit_version().UTF8String);
        NSString *mods = [support.path stringByAppendingPathComponent:@"Mods"];
        NSString *reason, *overlay = rom;
        NSDictionary<NSString *, NSString *> *layers = pjd_device_layers(mods, @PJD_MANIFEST_SHA, &reason);
        static const char *const kinds[][3] = {
            {"layer", "PJD_DEVICE_LAYER", "PJDIOS: device layer"},
            {"scenes", "PJD_DEVICE_SCENES", "PJDIOS: device scenes"},
            {"costumes", "PJD_DEVICE_COSTUMES", "PJDIOS: device costumes"},
            {"resources", "PJD_DEVICE_RESOURCES", "PJDIOS: device resources"},
        };
        for (size_t i = 0; i < sizeof kinds / sizeof *kinds; ++i) unsetenv(kinds[i][1]);
        for (size_t i = 0; i < sizeof kinds / sizeof *kinds; ++i) {
            NSString *layer = layers[@(kinds[i][0])];
            if (!layer) continue;
            overlay = [NSString stringWithFormat:@"%@/romfs:%@", layer, overlay];
            if (setenv(kinds[i][1], layer.fileSystemRepresentation, 1)) return false;
            fprintf(stderr, "%s %s\n", kinds[i][2], layer.lastPathComponent.UTF8String);
        }
        if (setenv("DM_ROMFS_OVERLAY", overlay.fileSystemRepresentation, 1)) return false;
        if (reason) {
            fprintf(stderr, "[RED] devmods: %s\n", reason.UTF8String);
            [reason writeToFile:[mods stringByAppendingPathComponent:@"boot-error.txt"]
                     atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
#endif
#if !defined(PJD_ENSEMBLE)
        if (pjd_open([support URLByAppendingPathComponent:@"PJDScores.sqlite3"].fileSystemRepresentation,
                                  &scores) != SQLITE_OK) return false;
#endif
#if PJD_EXTENSION
        NSURL *extra = [support URLByAppendingPathComponent:@"JP108-user1-records.sqlite3"];
        if (!extra || setenv("PJD_EXTENSION_DB", extra.fileSystemRepresentation, 1)) return false;
#endif
    }
    fprintf(stderr, "PJDIOS: %s, verified manifest %s, %lu DLC in %.2f s, JP " PJD_VERSION "\n",
            PJD_PURPOSE, PJD_MANIFEST_SHA, (unsigned long)dlc.count,
            NSProcessInfo.processInfo.systemUptime - started);
    return true;
}
