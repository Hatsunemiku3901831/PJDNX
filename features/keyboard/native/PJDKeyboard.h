// Included by DmGamepad.m after g_mu. The generated table stores addresses of SDK constants.
#include "PJDKeyMap.h"

static void publish(void);
enum { KBD_COUNT = sizeof pjd_keys / sizeof *pjd_keys };
static int kbd_functions[KBD_COUNT];
static int kbd_fn(size_t i) { return kbd_functions[i]; }
#include "PJDKeyRules.h"

static void kbd_replace(NSDictionary<NSString *, NSArray<NSString *> *> *bindings) {
    pthread_mutex_lock(&g_mu);
    BOOL changed = kbd_clear_locked();
    NSArray *functions = pjd_functions();
    for (size_t i = 0; i < KBD_COUNT; ++i) {
        kbd_functions[i] = bindings ? -1 : pjd_keys[i].fn;
        for (NSString *name in bindings) {
            if ([bindings[name] containsObject:pjd_keys[i].name]) {
                kbd_functions[i] = (int)[functions indexOfObject:name];
                break;
            }
        }
    }
    pthread_mutex_unlock(&g_mu);
    if (changed) publish();
}

static BOOL kbd_key(GCKeyCode code, BOOL pressed) {
    for (size_t i = 0; i < sizeof pjd_keys / sizeof *pjd_keys; ++i) {
        if (*pjd_keys[i].code != code) continue;
        pthread_mutex_lock(&g_mu);
        BOOL bound = kbd_fn(i) >= 0;
        BOOL changed = bound && kbd_update(i, pressed);
        pthread_mutex_unlock(&g_mu);
        if (changed) publish();
        return bound;
    }
    return NO;
}

#ifdef __IPHONE_OS_VERSION_MIN_REQUIRED
void pjd_keys_reload(void) {
    kbd_replace([NSUserDefaults.standardUserDefaults dictionaryForKey:@"EDAN.Keys.v1"]);
}

bool pjd_keyboard_connected(void) { return GCKeyboard.coalescedKeyboard != nil; }

static void (^kbd_record)(NSString *);
static NSString *kbd_candidate;

void pjd_record_key(void (^record)(NSString *)) {
    kbd_record = record;
    kbd_candidate = nil;
}

static void kbd_capture(GCKeyCode code, BOOL pressed, BOOL command) {
    if (command || code == GCKeyCodeLeftGUI || code == GCKeyCodeRightGUI) {
        kbd_candidate = nil;
        return;
    }
    for (size_t i = 0; i < KBD_COUNT; ++i) {
        if (*pjd_keys[i].code != code) continue;
        if (pressed && !kbd_candidate) kbd_candidate = pjd_keys[i].name;
        if (!pressed && kbd_candidate == pjd_keys[i].name) kbd_record(kbd_candidate);
        return;
    }
}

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
