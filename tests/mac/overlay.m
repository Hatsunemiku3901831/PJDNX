#import "PJDOverlay.h"
#import <QuartzCore/QuartzCore.h>

uint64_t mtl_present_count(void) {
    return CACurrentMediaTime() * 120;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSView *game = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1280, 720)];
        game.wantsLayer = YES;
        pjd_overlay(game);
        if (!game.subviews.count) {
            puts("off");
            return 0;
        }
        NSWindow *window = [[NSWindow alloc] initWithContentRect:game.frame styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:YES];
        window.contentView = game;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];
        [game layoutSubtreeIfNeeded];
        NSStackView *box = game.subviews[0];
        printf("%s\n", ((NSTextField *)box.arrangedSubviews[0]).stringValue.UTF8String);
        printf("%.0f %.0f\n", NSMinX(box.frame), 720 - NSMaxY(box.frame));
        printf("%d\n", [game hitTest:NSMakePoint(NSMidX(box.frame), NSMidY(box.frame))] == game);
    }
}
