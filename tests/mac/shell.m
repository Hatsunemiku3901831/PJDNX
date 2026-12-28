#import "PJDShell.h"

void pjd_open_manager(void) {}

int main(void) {
    @autoreleasepool {
        NSMenu *bar = pjd_menu(nil, nil, NO, NO, NO, NO, NO);
        for (NSMenuItem *group in bar.itemArray) {
            printf("%s", group.title.UTF8String);
            for (NSMenuItem *item in group.submenu.itemArray) {
                if (item.isSeparatorItem) continue;
                printf("\t%s", item.title.UTF8String);
                if (item.keyEquivalent.length) {
                    NSEventModifierFlags mask = item.keyEquivalentModifierMask;
                    if (mask & NSEventModifierFlagControl) printf("⌃");
                    if (mask & NSEventModifierFlagShift) printf("⇧");
                    if (mask & NSEventModifierFlagCommand) printf("⌘");
                    if (mask & ~(NSEventModifierFlagControl | NSEventModifierFlagShift | NSEventModifierFlagCommand))
                        return 1;
                    printf("%s", item.keyEquivalent.uppercaseString.UTF8String);
                }
            }
            puts("");
        }
    }
}
