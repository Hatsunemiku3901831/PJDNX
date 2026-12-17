// Included inside the EDAN DmGamepad implementation. The three paths
// (layout, pressed state, touch ownership) all index the same physical slots.
#pragma once

- (void)pjdCreate {
    _ps = [PJDPad new];
    [_ps load];
    for (int i = 0; i < 2; ++i) {
        _ring[i] = shape(_controls);
        _knob[i] = shape(_controls);
        CAShapeLayer *inner = [CAShapeLayer layer];
        inner.fillColor = nil;
        inner.lineWidth = 1.5;
        [_knob[i] addSublayer:inner];
    }
    for (int b = 0; b < B_N; ++b) {
        _key[b] = shape(_controls);
        if (b > B_Y && b < B_LEFT) {
            _label[b] = label(_key[b], PJDNames[b]);
        } else {
            _glyph[b] = [CAShapeLayer layer];
            _glyph[b].fillColor = nil;
            _glyph[b].lineCap = kCALineCapRound;
            _glyph[b].lineJoin = kCALineJoinRound;
            [_key[b] addSublayer:_glyph[b]];
        }
    }
}

- (void)pjdColors:(CGFloat)op shadow:(float)shadow {
    _cIdle = [UIColor colorWithRed:0.03 green:0.05 blue:0.11 alpha:0.47 * op];
    _cOn = [UIColor colorWithWhite:1 alpha:0.88 * op];
    _cLine = [UIColor colorWithWhite:1 alpha:0.65 * op];
    _cRingFill = [UIColor colorWithWhite:0.08 alpha:0.27 * op];
    _cText = [UIColor colorWithWhite:1 alpha:0.94 * op];
    _cTextOn = [UIColor colorWithWhite:0.1 alpha:op];
    _inks[B_A] = [UIColor colorWithRed:1 green:0.49 blue:0.46 alpha:op];
    _inks[B_B] = [UIColor colorWithRed:0.45 green:0.76 blue:1 alpha:op];
    _inks[B_X] = [UIColor colorWithRed:0.32 green:1 blue:0.81 alpha:op];
    _inks[B_Y] = [UIColor colorWithRed:1 green:0.63 blue:0.89 alpha:op];
    for (int i = 0; i < 2; ++i) {
        _ring[i].fillColor = _cRingFill.CGColor;
        _ring[i].strokeColor = _knob[i].strokeColor = _cLine.CGColor;
        _ring[i].shadowOpacity = _knob[i].shadowOpacity = shadow;
        ((CAShapeLayer *)_knob[i].sublayers.firstObject).strokeColor = _cLine.CGColor;
    }
}

- (void)pjdFinish:(BOOL)save {
    [self reset];
    if (save) [_ps save]; else [_ps load];
    [_editor removeFromSuperview];
    _editor = nil;
    _controls.backgroundColor = nil;
    [self setNeedsLayout];
    [self showMenu];
}

- (void)pjdEdit {
    if (_editor || !self.customOffered) return;
    [self reset];
    kbd_reset();
    __weak DmGamepad *weakSelf = self;
    _editor = [[PJDPadEditor alloc] initWithPad:_ps frame:self.bounds finish:^(BOOL save) {
        [weakSelf pjdFinish:save];
    }];
    _controls.backgroundColor = [UIColor colorWithWhite:0.025 alpha:0.55].CGColor;
    [self addSubview:_editor];
    [self setNeedsLayout];
}

// A font-independent symbol inside the same round cap on each side.
static CGPathRef pjdSymbol(int b, CGPoint c, CGFloat size) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGAffineTransform t = CGAffineTransformMake(size, 0, 0, size, c.x, c.y);
    if (b == B_A) {
        CGPathAddEllipseInRect(path, &t, CGRectMake(-1, -1, 2, 2));
    } else if (b == B_B) {
        CGPathMoveToPoint(path, &t, -0.83, -0.83);
        CGPathAddLineToPoint(path, &t, 0.83, 0.83);
        CGPathMoveToPoint(path, &t, -0.83, 0.83);
        CGPathAddLineToPoint(path, &t, 0.83, -0.83);
    } else if (b == B_X) {
        CGPathMoveToPoint(path, &t, 0, -1.1);
        CGPathAddLineToPoint(path, &t, 1.08, 0.85);
        CGPathAddLineToPoint(path, &t, -1.08, 0.85);
        CGPathCloseSubpath(path);
    } else if (b == B_Y) {
        CGPathAddRect(path, &t, CGRectMake(-0.87, -0.87, 1.74, 1.74));
    } else {
        t = CGAffineTransformRotate(t, (b - B_UP) * M_PI_2);
        CGPathMoveToPoint(path, &t, 0, 1);
        CGPathAddLineToPoint(path, &t, 0, -1);
        CGPathMoveToPoint(path, &t, -0.78, -0.2);
        CGPathAddLineToPoint(path, &t, 0, -1);
        CGPathAddLineToPoint(path, &t, 0.78, -0.2);
    }
    return path;
}

- (void)pjdLayout {
    _ps->swap = _swapFace;
    [_ps arrange:self.safe portrait:(self.bounds.size.height > self.bounds.size.width) unit:self.u];
    for (int b = 0; b < B_N; ++b) {
        PJDTarget t = _ps->targets[b];
        setPath(_key[b], circlePath(t.center, t.radius));
        _key[b].opacity = t.opacity;
        if (_glyph[b]) {
            int symbol = [_ps button:b];
            CGPathRef p = pjdSymbol(symbol, t.center, 0.475 * t.radius);
            _glyph[b].path = p;
            CGPathRelease(p);
            _glyph[b].lineWidth = MAX(1.8, 0.105 * t.radius);
        } else {
            placeLabel(_label[b], t.center, (b == B_PLUS || b == B_MINUS ? 1 : 0.72) * t.radius);
        }
    }
    for (int i = 0; i < 2; ++i) {
        PJDTarget t = _ps->targets[PJDStickL+i];
        setPath(_ring[i], circlePath(t.center, t.radius));
        _ring[i].opacity = _knob[i].opacity = t.opacity;
        CGFloat k = 0.44 * t.radius;
        _knob[i].bounds = CGRectMake(0, 0, 2*k, 2*k);
        setPath(_knob[i], circlePath(CGPointMake(k, k), k));
        CAShapeLayer *inner = (CAShapeLayer *)_knob[i].sublayers.firstObject;
        inner.frame = _knob[i].bounds;
        setPath(inner, circlePath(CGPointMake(k, k), k * 0.64));
    }
}

- (void)refresh {
    uint64_t all = _faceBits | _dpadBits | _btnBits;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int b = 0; b < B_N; ++b) {
        int symbol = [_ps button:b];
        BOOL on = (all >> symbol) & 1;
        _key[b].fillColor = (on ? _cOn : _cIdle).CGColor;
        _label[b].foregroundColor = (on ? _cTextOn : _cText).CGColor;
        UIColor *ink = symbol <= B_Y ? _inks[symbol] : _cText;
        _glyph[b].strokeColor = (on ? _cTextOn : ink).CGColor;
    }
    for (int i = 0; i < 2; ++i) {
        CGPoint h = [self stickCentre:i], o = [self knobOffset:i];
        _knob[i].position = CGPointMake(h.x + o.x, h.y + o.y);
        _knob[i].fillColor = (_stick[i] ? _cOn : _cIdle).CGColor;
    }
    [CATransaction commit];
}
