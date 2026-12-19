// Included by the EDAN copy of DmGamepad.m, after its Npad button enum.
#pragma once
#import <UIKit/UIKit.h>

// The two sticks are not drawn. Each takes any touch no key takes in its half of the
// pad, centred where the touch lands; only its radius and on/off state still count.
enum { PJDStickL = B_N, PJDStickR, PJDCount };
typedef struct {
    CGFloat x, y;                 // Safe-area fractions; -1 follows the default.
    CGFloat scale, opacity;
} PJDPlacement;

typedef struct {
    CGPoint center;
    CGFloat radius, hit, opacity;
    BOOL shown;
} PJDTarget;

static NSString *const PJDNames[PJDCount] = {
    @"○", @"×", @"△", @"□", @"L3", @"R3", @"L1", @"R1", @"L2", @"R2", @"+", @"−",
    @"←", @"↑", @"→", @"↓", @"左摇杆", @"右摇杆"
};
static NSString *const PJDPageNames[] = {@"EDAN.Touch.v1.wide", @"EDAN.Touch.v1.tall"};

static CGFloat pjdBound(CGFloat v, CGFloat lo, CGFloat hi) {
    return MIN(MAX(v, lo), hi);
}

static CGPoint pjdConstrain(CGPoint p, CGRect area, CGFloat r) {
    CGFloat dx = MIN(area.size.width * 0.5, r), dy = MIN(area.size.height * 0.5, r);
    return CGPointMake(pjdBound(p.x, CGRectGetMinX(area)+dx, CGRectGetMaxX(area)-dx),
                       pjdBound(p.y, CGRectGetMinY(area)+dy, CGRectGetMaxY(area)-dy));
}

// Offsets in one physical half of the pad. Both clusters use the same
// diamond, with a 32-unit radius and a 54-unit centre-to-key distance.
static CGPoint pjdHome(int b, CGRect area, CGFloat u) {
    const CGFloat mid = CGRectGetMidX(area), top = CGRectGetMinY(area), bottom = CGRectGetMaxY(area);
    if (b == B_PLUS || b == B_MINUS)
        return CGPointMake(mid + (b == B_PLUS ? 60 : -60)*u, top + 31*u);
    BOOL right = b <= B_Y || b == B_RS || b == B_R || b == B_ZR || b == PJDStickR;
    CGFloat edge = right ? CGRectGetMaxX(area) : CGRectGetMinX(area);
    CGFloat inward = right ? -u : u;
    if (b >= PJDStickL) return CGPointMake(edge + inward*231, bottom - 75*u);
    if (b == B_LS || b == B_RS) return CGPointMake(edge + inward*107, top + 36*u);
    if (b >= B_L && b <= B_ZR)
        return CGPointMake(edge + inward*43, top + (b == B_L || b == B_R ? 100 : 36)*u);
    CGPoint p = CGPointMake(edge + inward*105, bottom - 152*u);
    switch (b) {
        case B_X: case B_UP:    p.y -= 54*u; break;
        case B_A: case B_RIGHT: p.x += 54*u; break;
        case B_B: case B_DOWN:  p.y += 54*u; break;
        case B_Y: case B_LEFT:  p.x -= 54*u; break;
    }
    return p;
}

static CGFloat pjdBaseRadius(int b) {
    if (b >= PJDStickL) return 53;
    if (b <= B_Y || b >= B_LEFT) return 32;
    if (b == B_LS || b == B_RS) return 19;
    if (b == B_PLUS || b == B_MINUS) return 21;
    return 26;
}

@interface PJDPad : NSObject {
@public
    PJDTarget targets[PJDCount];
    CGRect area;
    CGFloat unit;
    BOOL portrait, swap;
    PJDPlacement pages[2][PJDCount];
}
- (void)load;
- (void)save;
- (void)resetPage:(int)page;
- (void)arrange:(CGRect)safe portrait:(BOOL)tall unit:(CGFloat)u;
- (int)nearest:(CGPoint)p;
- (int)stickAt:(CGPoint)p;
- (int)button:(int)position;
- (uint64_t)buttonsAt:(CGPoint)p first:(int)first;
@end

@implementation PJDPad
- (void)resetPage:(int)page {
    for (int b = 0; b < PJDCount; ++b) pages[page][b] = (PJDPlacement){-1, -1, 1, 1};
}

- (void)load {
    for (int page = 0; page < 2; ++page) {
        [self resetPage:page];
        NSArray *rows = [NSUserDefaults.standardUserDefaults arrayForKey:PJDPageNames[page]];
        if (rows.count != PJDCount) continue;
        for (int b = 0; b < PJDCount; ++b) {
            NSArray *row = rows[b];
            if (![row isKindOfClass:NSArray.class] || row.count != 4) continue;
            BOOL numeric = YES;
            for (id n in row) if (![n isKindOfClass:NSNumber.class]) numeric = NO;
            if (!numeric) continue;
            PJDPlacement p = {[row[0] doubleValue], [row[1] doubleValue],
                              [row[2] doubleValue], [row[3] doubleValue]};
            BOOL automatic = p.x == -1 && p.y == -1;
            if ((automatic || (p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1)) &&
                p.scale >= 0.65 && p.scale <= 1.65 && p.opacity >= 0.15 && p.opacity <= 1)
                pages[page][b] = p;
        }
    }
}

- (void)save {
    for (int page = 0; page < 2; ++page) {
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:PJDCount];
        for (int b = 0; b < PJDCount; ++b) {
            PJDPlacement p = pages[page][b];
            [rows addObject:@[@(p.x), @(p.y), @(p.scale), @(p.opacity)]];
        }
        [NSUserDefaults.standardUserDefaults setObject:rows forKey:PJDPageNames[page]];
    }
}

- (void)arrange:(CGRect)safe portrait:(BOOL)tall unit:(CGFloat)u {
    area = safe;
    portrait = tall;
    unit = u;
    for (int b = 0; b < PJDCount; ++b) {
        PJDPlacement p = pages[tall][b];
        CGPoint center = p.x < 0 ? pjdHome(b, safe, u) :
            CGPointMake(safe.origin.x + p.x*safe.size.width, safe.origin.y + p.y*safe.size.height);
        CGFloat radius = pjdBaseRadius(b)*u*p.scale;
        CGFloat hit = MAX(22, radius*(b >= PJDStickL ? 1.12 : 1.23));
        targets[b].center = pjdConstrain(center, safe, hit);
        targets[b].radius = radius;
        targets[b].hit = hit;
        targets[b].opacity = p.opacity;
    }
}

- (int)nearest:(CGPoint)p {
    int best = -1;
    CGFloat rank = 1;
    for (int b = 0; b < B_N; ++b) {   // keys only
        PJDTarget t = targets[b];
        if (!t.shown) continue;
        CGFloat distance = hypot(p.x - t.center.x, p.y - t.center.y)/t.hit;
        if (distance <= rank) { best = b; rank = distance; }
    }
    return best;
}

// The stick of the half p lies in, or -1 while that stick is switched off.
- (int)stickAt:(CGPoint)p {
    int i = p.x >= CGRectGetMidX(area);
    return targets[PJDStickL+i].shown ? i : -1;
}

- (int)button:(int)position {
    return swap && position <= B_Y ? position ^ 1 : position;
}

- (uint64_t)buttonsAt:(CGPoint)p first:(int)first {
    uint64_t mask = 0;
    for (int b = first; b < first + 4; ++b) {
        PJDTarget t = targets[b];
        if (t.shown && hypot(p.x - t.center.x, p.y - t.center.y) <= t.hit)
            mask |= 1ull << [self button:b];
    }
    return mask;
}
@end
