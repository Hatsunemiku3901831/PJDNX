#import "PJDMacKeys.h"
#include "input_map.h"

#include "PJDMacKeyMap.h"
enum { KBD_COUNT = IM_KEYS };
static int kbd_fn(size_t i) { return g_keys.fn[i]; }
#include "PJDKeyRules.h"

static bool pjd_key(unsigned code, bool down) {
    return key_map_fn(&g_keys, code) >= 0 && kbd_update(code, down);
}

NSString *pjd_configure_keys(id keys) {
    if (!keys) return nil;
    NSString *invalid = @"键位设置格式不对。";
    if (![keys isKindOfClass:NSDictionary.class]) return invalid;
    NSDictionary *codes = pjd_codes();
    NSArray *functions = pjd_functions();
    memset(g_keys.fn, -1, sizeof g_keys.fn);
    for (NSString *name in keys) {
        NSUInteger fn = [functions indexOfObject:name];
        if (fn == NSNotFound) return [NSString stringWithFormat:@"键位设置里有不认识的功能：%@", name];
        if (![keys[name] isKindOfClass:NSArray.class]) return invalid;
        for (id key in keys[name]) {
            NSNumber *code = codes[key];
            if (!code) return [NSString stringWithFormat:@"键位设置里有不认识的键：%@", key];
            g_keys.fn[code.intValue] = (int8_t)fn;
        }
    }
    return nil;
}
