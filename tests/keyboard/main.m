// Capture the actual assembled publish() output without UIKit or a running game.
#import <GameController/GameController.h>
#include <assert.h>
#include <pthread.h>
#include "input_map.h"
#include "gamepad.h"

static uint64_t buttons;
static int lx, ly, rx, ry, publications;
void dm_input_set(uint64_t b, int32_t x, int32_t y, int32_t u, int32_t v) {
    buttons = b;
    lx = x; ly = y; rx = u; ry = v;
    ++publications;
}

static void expect(uint64_t b, int x, int y, int u, int v) {
    assert(buttons == b);
    assert(lx == x * DM_STICK_MAX && ly == y * DM_STICK_MAX);
    assert(rx == u * DM_STICK_MAX && ry == v * DM_STICK_MAX);
}

#define down(key) assert(kbd_key(GCKeyCode##key, YES))
#define up(key) assert(kbd_key(GCKeyCode##key, NO))
#define horizontal(x, u) expect(0, x, 0, u, 0)
#define neutral() horizontal(0, 0)

static void individual(void) {
    assert(!kbd_key(GCKeyCodeKeyJ, YES));
    const struct { GCKeyCode key; uint64_t button; } cases[] = {
        {GCKeyCodeKeyW, DM_BTN_UP}, {GCKeyCodeKeyA, DM_BTN_LEFT},
        {GCKeyCodeKeyS, DM_BTN_DOWN}, {GCKeyCodeKeyD, DM_BTN_RIGHT},
        {GCKeyCodeKeyO, DM_BTN_X}, {GCKeyCodeKeyK, DM_BTN_Y},
        {GCKeyCodeKeyL, DM_BTN_B}, {GCKeyCodeSemicolon, DM_BTN_A},
        {GCKeyCodeLeftShift, DM_BTN_L}, {GCKeyCodeSpacebar, DM_BTN_R},
        {GCKeyCodeReturnOrEnter, DM_BTN_A}, {GCKeyCodeEscape, DM_BTN_PLUS},
        {GCKeyCodeKeyZ, DM_BTN_ZL}, {GCKeyCodeKeyC, DM_BTN_ZR},
        {GCKeyCodeKeyF, DM_BTN_LS}, {GCKeyCodeKeyG, DM_BTN_RS},
        {GCKeyCodeTab, DM_BTN_MINUS}, {GCKeyCodeUpArrow, DM_BTN_UP},
        {GCKeyCodeLeftArrow, DM_BTN_LEFT}, {GCKeyCodeDownArrow, DM_BTN_DOWN},
        {GCKeyCodeRightArrow, DM_BTN_RIGHT},
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; ++i) {
        assert(kbd_key(cases[i].key, YES));
        expect(cases[i].button, 0, 0, 0, 0);
        assert(kbd_key(cases[i].key, NO));
        neutral();
    }
    down(KeyQ); horizontal(-1, 0); up(KeyQ); neutral();
    down(KeyE); horizontal(1, 0); up(KeyE); neutral();
    down(KeyI); horizontal(0, -1); up(KeyI); neutral();
    down(KeyP); horizontal(0, 1); up(KeyP); neutral();
}

static void chords(void) {
    down(KeyW); down(KeyA); down(KeyS); down(KeyD);
    const int dpad = DM_BTN_UP | DM_BTN_LEFT | DM_BTN_DOWN | DM_BTN_RIGHT;
    expect(dpad, 0, 0, 0, 0);
    down(KeyO); down(KeyK); down(KeyL); down(Semicolon);
    expect(dpad | DM_BTN_A | DM_BTN_B | DM_BTN_X | DM_BTN_Y, 0, 0, 0, 0);
    down(UpArrow); up(KeyW); down(ReturnOrEnter); up(Semicolon);
    up(KeyA); up(KeyS); up(KeyD); up(KeyO); up(KeyK); up(KeyL);
    expect(DM_BTN_UP | DM_BTN_A, 0, 0, 0, 0);
    up(UpArrow); up(ReturnOrEnter); neutral();
    down(LeftShift); down(LeftArrow); expect(DM_BTN_L | DM_BTN_LEFT, 0, 0, 0, 0);
    kbd_reset(); neutral();
}

static void slides(void) {
    down(KeyQ); down(KeyI); horizontal(-1, -1); kbd_reset();
    down(KeyE); down(KeyP); horizontal(1, 1); kbd_reset();
    down(KeyQ); down(KeyP); horizontal(-1, 1); kbd_reset();
    down(KeyE); down(KeyI); horizontal(1, -1); kbd_reset();
    down(KeyE); down(KeyQ); horizontal(1, -1); kbd_reset();
    down(KeyI); down(KeyP); horizontal(1, -1); kbd_reset();
    down(KeyP); down(KeyI); horizontal(-1, 1); kbd_reset();

    int start = publications;
    down(KeyQ); horizontal(-1, 0);
    down(KeyE); horizontal(-1, 1);
    up(KeyQ); horizontal(0, 1);
    down(KeyQ); horizontal(-1, 1);
    up(KeyE); horizontal(-1, 0);
    down(KeyE); horizontal(-1, 1);
    assert(publications == start + 6);
    down(KeyI); horizontal(-1, -1);
    down(KeyE); horizontal(-1, -1); // key repeat cannot reclaim a displaced axis
    up(KeyE); horizontal(-1, -1);
    up(KeyI); horizontal(-1, 0);
    up(KeyQ); neutral();

    down(KeyQ); down(KeyR); down(KeyE); up(KeyQ); horizontal(-1, 1);
    up(KeyR); horizontal(0, 1);
    down(KeyT); down(KeyB); expect(0, 0, 1, 1, -1);
    up(KeyT); expect(0, 0, 0, 1, -1);
    up(KeyB); down(KeyN); down(KeyY); expect(0, 0, 1, 1, -1);
    down(KeyW); down(KeyQ);
    kbd_reset(); neutral();
    assert(!kbd.held);
    for (int s = 0; s < 2; ++s)
        for (int a = 0; a < 2; ++a) assert(!kbd.owner[s][a]);
    down(KeyI); horizontal(0, -1); up(KeyI); neutral();
}

// Enumerate one press and one release per slide key, including overlapping holds.
static int interleavings(unsigned pressed, unsigned released) {
    const GCKeyCode keys[] = {GCKeyCodeKeyQ, GCKeyCodeKeyE, GCKeyCodeKeyI, GCKeyCodeKeyP};
    if (released == 15) {
        neutral();
        assert(!kbd.held && !kbd.owner[0][0] && !kbd.owner[1][0]);
        return 1;
    }
    int count = 0;
    for (int i = 0; i < 4; ++i) {
        unsigned bit = 1u << i;
        if (released & bit) continue;
        typeof(kbd) saved = kbd;
        int left = lx, right = rx;
        BOOL press = !(pressed & bit);
        assert(kbd_key(keys[i], press));
        assert(!buttons && !ly && !ry);
        int changed = (left != lx) + (right != rx);
        assert(changed <= 1);
        if (press) {
            if (!left || !right) assert(changed == 1);
            int direction = i % 2 ? DM_STICK_MAX : -DM_STICK_MAX;
            if (left != lx) assert(lx == direction);
            if (right != rx) assert(rx == direction);
        } else {
            assert((left == lx || !lx) && (right == rx || !rx));
        }
        count += interleavings(pressed | bit, press ? released : released | bit);
        kbd = saved;
        publish();
    }
    return count;
}

static const uint64_t directions = DM_BTN_UP | DM_BTN_DOWN | DM_BTN_LEFT | DM_BTN_RIGHT;

static void face_chords(void) {
    kbd_replace(@{@"SquareTriangleCross": @[@"KeyJ"], @"SquareTriangleCircle": @[@"KeyU"],
                  @"SquareCrossCircle": @[@"KeyV"], @"TriangleCrossCircle": @[@"KeyB"],
                  @"SquareTriangleCrossCircle": @[@"Spacebar"], @"Circle": @[@"Semicolon"],
                  @"LStickLeft": @[@"KeyQ"], @"LStickRight": @[@"KeyE"]});
    const uint64_t all = DM_BTN_A | DM_BTN_B | DM_BTN_X | DM_BTN_Y;
    int start = publications;
    down(KeyJ); expect(all ^ DM_BTN_A, 0, 0, 0, 0);
    assert(publications == start + 1);
    down(KeyU); expect(all, 0, 0, 0, 0);
    up(KeyJ); expect(all ^ DM_BTN_B, 0, 0, 0, 0);
    up(KeyU); neutral();
    down(KeyV); expect(all ^ DM_BTN_X, 0, 0, 0, 0); up(KeyV);
    down(KeyB); expect(all ^ DM_BTN_Y, 0, 0, 0, 0); up(KeyB);
    down(KeyQ); down(KeyE);
    start = publications;
    down(Spacebar); expect(directions, -1, 0, 1, 0);
    assert(publications == start + 1);
    down(Semicolon); expect(directions | DM_BTN_A, -1, 0, 1, 0);
    up(Spacebar); expect(DM_BTN_A, -1, 0, 1, 0);
    up(Semicolon); horizontal(-1, 1);
    kbd_reset(); neutral();
}

static void interrupt_chords(void) {
    kbd_replace(@{@"SquareTriangleCross": @[@"LeftShift"], @"SquareTriangleCrossCircle": @[@"Spacebar", @"KeyV"],
                  @"Triangle": @[@"KeyI"], @"Square": @[@"KeyJ"], @"Cross": @[@"KeyK"],
                  @"Circle": @[@"KeyL", @"ReturnOrEnter"], @"L1": @[@"KeyQ"], @"Up": @[@"KeyW"]});
    const uint64_t all = DM_BTN_A | DM_BTN_B | DM_BTN_X | DM_BTN_Y;
    down(Spacebar); down(KeyI); expect(directions | DM_BTN_X, 0, 0, 0, 0);
    up(KeyI); expect(directions, 0, 0, 0, 0);
    down(KeyW); down(Spacebar); expect(directions, 0, 0, 0, 0);
    up(Spacebar); expect(DM_BTN_UP, 0, 0, 0, 0);
    up(KeyW); neutral();
    down(LeftShift); down(KeyK); expect(DM_BTN_B, 0, 0, 0, 0);
    up(KeyK); down(LeftShift); neutral();
    up(LeftShift); down(LeftShift); expect(all ^ DM_BTN_A, 0, 0, 0, 0);
    down(KeyL); expect(DM_BTN_A, 0, 0, 0, 0);
    up(KeyL); up(LeftShift); neutral();
    down(KeyI); down(KeyV); down(LeftShift); down(KeyQ); down(KeyI);
    expect(directions | (all ^ DM_BTN_A) | DM_BTN_L, 0, 0, 0, 0);
    down(ReturnOrEnter); expect(directions | DM_BTN_A | DM_BTN_X | DM_BTN_L, 0, 0, 0, 0);
    up(ReturnOrEnter); up(KeyI); up(KeyQ); expect(directions, 0, 0, 0, 0);
    up(KeyV); up(LeftShift); neutral();
}

static void remap(void) {
    kbd_replace(@{@"Circle": @[@"KeyZ", @"F12"]});
    down(KeyZ); expect(DM_BTN_A, 0, 0, 0, 0);
    down(F12); up(KeyZ); expect(DM_BTN_A, 0, 0, 0, 0);
    up(F12); neutral();
    assert(!kbd_key(GCKeyCodeSemicolon, YES));
    assert(!kbd_key(GCKeyCodeReturnOrEnter, YES));
    assert(!kbd_key(GCKeyCodeKeyQ, YES));
    neutral();
    down(F12);
    kbd_replace(@{@"LStickLeft": @[@"KeyJ"], @"LStickRight": @[@"KeyE"]});
    neutral();
    down(KeyJ); down(KeyE); horizontal(-1, 1);
    up(KeyJ); horizontal(0, 1);
    kbd_replace(@{});
    neutral();
    assert(!kbd_key(GCKeyCodeKeyE, YES));
    kbd_replace(nil);
}

int main(void) {
    face_chords();
    interrupt_chords();
    remap();
    individual();
    chords();
    slides();
    assert(interleavings(0, 0) == 2520);
    return 0;
}
