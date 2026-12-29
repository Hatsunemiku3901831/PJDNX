#import "PJDShell.h"
#import "PJDMac.h"
#include <errno.h>

@interface PJDShell : NSObject
@end

@implementation PJDShell
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!(NSEvent.modifierFlags & NSEventModifierFlagOption)) return YES;
    pjd_open_manager();
    return NO;
}

+ (void)manager:(id)sender {
    pjd_open_manager();
}

+ (void)releasePage:(id)sender {
    NSURL *url = [NSURL URLWithString:@"https://github.com/Hatsunemiku3901831/PJDNX/releases/latest"];
    [NSWorkspace.sharedWorkspace openURL:url];
}
@end

static NSMenu *submenu(NSMenu *bar, NSString *title) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu = menu;
    return menu;
}

NSMenu *pjd_menu(id view, id shots, BOOL top, BOOL fixedTop, BOOL pause, BOOL fixedFocus, BOOL muted) {
    NSWindow.allowsAutomaticWindowTabbing = NO;
    NSMenu *bar = [NSMenu new];
    NSEventModifierFlags shifted = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    NSMenu *app = submenu(bar, @"应用");
    [app addItemWithTitle:@"关于" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItemWithTitle:@"检查更新…" action:@selector(releasePage:) keyEquivalent:@""].target = PJDShell.class;
    [app addItemWithTitle:@"MOD 管理" action:@selector(manager:) keyEquivalent:@""].target = PJDShell.class;
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"隐藏" action:@selector(hide:) keyEquivalent:@""];
    [app addItemWithTitle:@"隐藏其他" action:@selector(hideOtherApplications:) keyEquivalent:@""];
    [app addItemWithTitle:@"全部显示" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:PJD_QUIT action:@selector(terminate:) keyEquivalent:@"q"];

    NSMenu *display = submenu(bar, @"显示");
    [display addItemWithTitle:@"进入全屏幕" action:@selector(toggleFullScreen:) keyEquivalent:@"f"]
        .keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagControl;
    NSMenuItem *pin = [display addItemWithTitle:@"窗口置顶" action:fixedTop ? nil : @selector(toggleKeepOnTop:)
                                 keyEquivalent:@""];
    pin.target = view;
    pin.state = top;
    [display addItem:NSMenuItem.separatorItem];
    NSMenuItem *shot = [display addItemWithTitle:@"截图" action:@selector(takeScreenshot:) keyEquivalent:@"s"];
    shot.target = shots;
    shot.keyEquivalentModifierMask = shifted;
    [display addItemWithTitle:@"打开截图文件夹" action:@selector(showScreenshots:) keyEquivalent:@""].target = shots;

    NSMenu *controls = submenu(bar, @"控制");
    NSMenuItem *pads = [controls addItemWithTitle:@"重新分配手柄" action:@selector(reassignPlayers:) keyEquivalent:@"p"];
    pads.target = view;
    pads.keyEquivalentModifierMask = shifted;
    NSMenuItem *focus = [controls addItemWithTitle:@"切走时暂停" action:fixedFocus ? nil : @selector(togglePauseOnFocusLoss:)
                                     keyEquivalent:@""];
    focus.target = view;
    focus.state = pause;
    NSMenuItem *mute = [controls addItemWithTitle:@"静音" action:@selector(toggleMuteSound:) keyEquivalent:@"m"];
    mute.target = view;
    mute.keyEquivalentModifierMask = shifted;
    mute.state = muted;

    NSMenu *window = submenu(bar, @"窗口");
    [window addItemWithTitle:@"缩放" action:@selector(performZoom:) keyEquivalent:@""];
    [window addItemWithTitle:@"前置全部窗口" action:@selector(arrangeInFront:) keyEquivalent:@""];
    NSApp.windowsMenu = window;
    NSMenu *help = submenu(bar, @"帮助");
    [help addItemWithTitle:@"说明书" action:@selector(releasePage:) keyEquivalent:@""].target = PJDShell.class;
    NSApp.helpMenu = help;
    return bar;
}

NSAlert *pjd_save_alert(int err) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"保存失败";
    alert.informativeText = err == ENOSPC ? @"存储空间已满，进度未保存。请释放空间后重新保存。"
        : [NSString stringWithFormat:@"保存失败（错误码 %d），进度未保存。", err];
    [alert addButtonWithTitle:PJD_OK];
    return alert;
}

NSAlert *pjd_gpu_alert(void) {
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleCritical;
    alert.messageText = @"显卡停止了工作";
    alert.informativeText = @"系统不再替游戏画图，游戏只能退出。日志在管理器里能打开。";
    [alert addButtonWithTitle:PJD_QUIT];
    return alert;
}
