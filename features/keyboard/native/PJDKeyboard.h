// Included by DmGamepad.m after g_mu. The generated table stores addresses of SDK constants.
#include "PJDKeyMap.h"

static void publish(void);
static struct {
    BOOL down[sizeof pjd_keys / sizeof *pjd_keys];
    uint32_t held;
    int owner[2][2];  // [stick][axis], zero for neutral, otherwise IM_LUP ... IM_RRIGHT
} kbd;

static void kbd_direction(int fn, BOOL pressed) {
    int home = fn >= IM_RUP;
    int axis = (fn == IM_LUP || fn == IM_LDOWN || fn == IM_RUP || fn == IM_RDOWN);
    int *local = &kbd.owner[home][axis], *other = &kbd.owner[1-home][axis];
    if (pressed) {
        if (*local && !*other) *other = fn;
        else *local = fn;
    } else {
        if (*local == fn) *local = 0;
        if (*other == fn) *other = 0;
    }
}

static int32_t kbd_axis(int stick, int axis) {
    int fn = kbd.owner[stick][axis];
    if (!fn) return 0;
    return (fn == IM_LUP || fn == IM_RUP || fn == IM_LRIGHT || fn == IM_RRIGHT)
        ? DM_STICK_MAX : -DM_STICK_MAX;
}

static BOOL kbd_key(GCKeyCode code, BOOL pressed) {
    for (size_t i = 0; i < sizeof pjd_keys / sizeof *pjd_keys; ++i) {
        if (*pjd_keys[i].code != code) continue;
        pthread_mutex_lock(&g_mu);
        kbd.down[i] = pressed;
        uint32_t before = kbd.held;
        kbd.held = 0;
        for (size_t j = 0; j < sizeof pjd_keys / sizeof *pjd_keys; ++j)
            if (kbd.down[j]) kbd.held |= 1u << pjd_keys[j].fn;
        BOOL changed = before != kbd.held;
        if (changed && pjd_keys[i].fn >= IM_LUP) kbd_direction(pjd_keys[i].fn, pressed);
        pthread_mutex_unlock(&g_mu);
        if (changed) publish();
        return YES;
    }
    return NO;
}

static BOOL kbd_clear_locked(void) {
    BOOL had = kbd.held != 0;
    memset(&kbd, 0, sizeof kbd);
    return had;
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
