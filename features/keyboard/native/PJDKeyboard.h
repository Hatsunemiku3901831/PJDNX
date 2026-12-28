// Included by DmGamepad.m after g_mu. The generated table stores addresses of SDK constants.
#include "PJDKeyMap.h"

static void publish(void);
enum { KBD_COUNT = sizeof pjd_keys / sizeof *pjd_keys };
static int kbd_fn(size_t i) { return pjd_keys[i].fn; }
#include "PJDKeyRules.h"

static BOOL kbd_key(GCKeyCode code, BOOL pressed) {
    for (size_t i = 0; i < sizeof pjd_keys / sizeof *pjd_keys; ++i) {
        if (*pjd_keys[i].code != code) continue;
        pthread_mutex_lock(&g_mu);
        BOOL changed = kbd_update(i, pressed);
        pthread_mutex_unlock(&g_mu);
        if (changed) publish();
        return YES;
    }
    return NO;
}

#ifdef __IPHONE_OS_VERSION_MIN_REQUIRED
static void kbd_connected(UIView *view) {
    LOG("EDAN keyboard connected: %s", PJD_KEYBOARD_SHA);
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 144, 38)];
    label.text = @"已连接键盘";
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    label.layer.cornerRadius = 12;
    label.clipsToBounds = YES;
    label.userInteractionEnabled = NO;
    label.center = CGPointMake(CGRectGetMidX(view.bounds), 90);
    label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [view addSubview:label];
    [UIView animateWithDuration:0.25 delay:1.75 options:UIViewAnimationOptionAllowUserInteraction
        animations:^{ label.alpha = 0; } completion:^(BOOL finished) { [label removeFromSuperview]; }];
}
#endif
