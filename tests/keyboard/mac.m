#import "PJDMacKeys.m"
#include <assert.h>

static void expect(uint64_t buttons, int left, int right) {
    assert(key_state_buttons(kbd.held) == buttons);
    assert(kbd_axis(0, 0) == left * DM_STICK_MAX && kbd_axis(1, 0) == right * DM_STICK_MAX);
    assert(!kbd_axis(0, 1) && !kbd_axis(1, 1));
}

int main(void) {
    @autoreleasepool {
        assert(!pjd_configure_keys(nil));
        pjd_key(41, true); pjd_key(36, true); pjd_key(41, false);
        expect(DM_BTN_A, 0, 0);
        pjd_key(36, false); expect(0, 0, 0);
        pjd_key(56, true); pjd_key(123, true);
        expect(DM_BTN_L | DM_BTN_LEFT, 0, 0);
        kbd_clear_locked(); expect(0, 0, 0);
        pjd_key(12, true); expect(0, -1, 0);
        pjd_key(15, true); pjd_key(14, true); pjd_key(12, false);
        expect(0, -1, 1);
        pjd_key(15, false); expect(0, 0, 1);
        pjd_key(13, true); pjd_key(12, true);
        kbd_clear_locked(); expect(0, 0, 0);
        assert(!pjd_configure_keys(@{@"SquareTriangleCross": @[@"KeyJ"],
                                     @"SquareTriangleCrossCircle": @[@"Spacebar"], @"Triangle": @[@"KeyI"]}));
        const uint64_t directions = DM_BTN_UP | DM_BTN_DOWN | DM_BTN_LEFT | DM_BTN_RIGHT;
        pjd_key(49, true); expect(directions, 0, 0);
        pjd_key(38, true); pjd_key(49, false); expect(DM_BTN_B | DM_BTN_X | DM_BTN_Y, 0, 0);
        pjd_key(38, false); expect(0, 0, 0);
        pjd_key(49, true); pjd_key(34, true); expect(directions | DM_BTN_X, 0, 0);
        pjd_key(34, false); pjd_key(49, true); expect(directions, 0, 0);
        pjd_key(49, false); pjd_key(49, true); expect(directions, 0, 0);
        pjd_key(49, false); pjd_key(38, true); pjd_key(34, true); expect(DM_BTN_X, 0, 0);
        pjd_key(34, false); expect(0, 0, 0);
        pjd_key(38, false); pjd_key(38, true); expect(DM_BTN_B | DM_BTN_X | DM_BTN_Y, 0, 0);
        pjd_key(38, false); expect(0, 0, 0);
        assert(!pjd_configure_keys(@{@"Circle": @[@"KeyZ", @"F12"]}));
        assert(!pjd_key(36, true) && !pjd_key(12, true));
        pjd_key(6, true); pjd_key(111, true); pjd_key(6, false);
        expect(DM_BTN_A, 0, 0);
        pjd_key(111, false); expect(0, 0, 0);
        assert([pjd_configure_keys(@{@"Circle": @[@"KeyFoo"]}) isEqual:@"键位设置里有不认识的键：KeyFoo"]);
        assert([pjd_configure_keys(@{@"Foo": @[]}) isEqual:@"键位设置里有不认识的功能：Foo"]);
        assert([pjd_configure_keys(@[]) isEqual:@"键位设置格式不对。"]);
        assert([pjd_configure_keys(@{@"Circle": @"KeyZ"}) isEqual:@"键位设置格式不对。"]);
    }
}
