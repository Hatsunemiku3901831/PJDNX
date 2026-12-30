#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include "PJDBuild.h"

extern NSString *pjd_modkit_version(void);
extern void pjd_measure_ensemble(void);
extern bool pjd_device_boot(void);

bool pjd_boot(void) {
    NSArray *keys = NSProcessInfo.processInfo.environment.allKeys;
    for (NSString *k in keys) {
        if ([k hasPrefix:@"DM_AOC_OVERLAY_"] || [k hasPrefix:@"DM_CHEATS"] ||
            [k hasPrefix:@"DM_ROMFS"] || [k hasPrefix:@"DM_SAVE"] || [k hasPrefix:@"DM_NETWORK"])
            unsetenv(k.UTF8String);
    }
    (void)PJD_SET_ENV;
    setenv("DM_GAME_MENU_TEXT", "游戏设置\n手柄布局\n点按\n由 env.txt 设置\n截图\n触控设置", 1);
    setenv("DM_CTRL_PROMPT_TEXT", "需要 {min} 位玩家\n请按下每个手柄上的任意按键加入。\n玩家：{joined} / {min}\n完成\n取消", 1);
    setenv("DM_LAUNCHER", "0", 1);
    setenv("DM_SAVED_CHOICES", "0", 1);
    NSString *language = [NSBundle.mainBundle objectForInfoDictionaryKey:@"DMLanguage"];
    setenv("DM_LANG", language.UTF8String, 1);
    setenv("DM_NETWORK", "off", 1);
    setenv("DM_ENV_FILE_KEYS", "DM_LANG DM_NETWORK DM_LAUNCHER " PJD_ENV_KEYS, 1);
    setenv("DM_USER", "1", 1);

    // The first call into ModKit selects the package's tables.
    setenv("PJD_PACKAGE", PJD_PACKAGE, 1);
    fprintf(stderr, "PJDIOS: modkit %s, JP " PJD_VERSION "\n", pjd_modkit_version().UTF8String);
    pjd_measure_ensemble();
    bool ready = pjd_device_boot();
    fprintf(stderr, "PJDIOS: function mods %s, Metal link=%s renderCap=%s FIFO=%s framegen=" PJD_DM_FRAMEGEN "\n",
            PJD_FUNCTION_MODS, getenv("DM_PRESENT_LINK"), getenv("DM_PRESENT_HZ"), PJD_DM_PRESENT_FIFO);
    return ready;
}
