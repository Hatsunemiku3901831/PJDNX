// EDAN touch editor. A full-size sibling above the pad layers owns editing
// touches. The game never receives a drag or a toolbar press.
#pragma once

@interface PJDPadEditor : UIView
- (instancetype)initWithPad:(PJDPad *)pad frame:(CGRect)frame finish:(void (^)(BOOL))finish;
- (void)sync;
@end

@implementation PJDPadEditor {
    PJDPad *_pad;
    void (^_finish)(BOOL);
    UIView *_panel;
    UILabel *_title, *_sizeCaption, *_alphaCaption;
    UIButton *_cancel, *_save, *_restore, *_flip;
    UISegmentedControl *_scope;
    UISlider *_size, *_alpha;
    CAShapeLayer *_focus;
    BOOL _atBottom;
    int _selected;
    __weak UITouch *_drag;
    CGPoint _last;
    CGRect _lastArea;
}

- (instancetype)initWithPad:(PJDPad *)pad frame:(CGRect)frame finish:(void (^)(BOOL))finish {
    if (!(self = [super initWithFrame:frame])) return nil;
    _pad = pad;
    _finish = [finish copy];
    _selected = B_A;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.accessibilityViewIsModal = YES;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tintColor = [UIColor colorWithRed:0.24 green:0.94 blue:0.84 alpha:1];

    _focus = [CAShapeLayer layer];
    _focus.fillColor = UIColor.clearColor.CGColor;
    _focus.lineWidth = 2.5;
    _focus.strokeColor = self.tintColor.CGColor;
    _focus.shadowColor = UIColor.blackColor.CGColor;
    _focus.shadowOpacity = 0.5;
    _focus.shadowRadius = 3;
    _focus.shadowOffset = CGSizeZero;
    [self.layer addSublayer:_focus];

    _panel = [UIView new];
    _panel.backgroundColor = [UIColor colorWithRed:0.045 green:0.09 blue:0.15 alpha:0.97];
    _panel.layer.cornerRadius = 20;
    _panel.layer.cornerCurve = kCACornerCurveContinuous;
    _panel.layer.borderWidth = 1;
    _panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    _panel.layer.shadowOpacity = 0.25;
    _panel.layer.shadowOffset = CGSizeMake(0, 6);
    _panel.layer.shadowRadius = 14;
    [self addSubview:_panel];
    _cancel = [self button:@"取消" action:@selector(cancel)];
    _save = [self button:@"保存" action:@selector(save)];
    UIButtonConfiguration *primary = UIButtonConfiguration.filledButtonConfiguration;
    primary.title = @"保存";
    primary.baseForegroundColor = _panel.backgroundColor;
    primary.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    primary.contentInsets = NSDirectionalEdgeInsetsMake(6, 10, 6, 10);
    _save.configuration = primary;
    _restore = [self button:@"恢复默认" action:@selector(restore)];
    _flip = [self button:@"移到底部" action:@selector(flip)];
    _title = [self caption:16];
    _title.textAlignment = NSTextAlignmentCenter;
    _scope = [[UISegmentedControl alloc] initWithItems:@[@"单键", @"整组"]];
    _scope.selectedSegmentIndex = 0;
    _scope.selectedSegmentTintColor = [UIColor colorWithRed:0.09 green:0.43 blue:0.46 alpha:1];
    [_scope addTarget:self action:@selector(sync) forControlEvents:UIControlEventValueChanged];
    [_panel addSubview:_scope];

    _sizeCaption = [self caption:13];
    _alphaCaption = [self caption:13];
    _size = [self slider:@"大小" min:65 max:165];
    _alpha = [self slider:@"不透明度" min:15 max:100];
    return self;
}

- (UIButton *)button:(NSString *)text action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    [b setTitle:text forState:UIControlStateNormal];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [_panel addSubview:b];
    return b;
}

- (UILabel *)caption:(CGFloat)size {
    UILabel *label = [UILabel new];
    label.font = [UIFont monospacedDigitSystemFontOfSize:size weight:UIFontWeightMedium];
    label.textColor = UIColor.whiteColor;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.7;
    [_panel addSubview:label];
    return label;
}

- (UISlider *)slider:(NSString *)text min:(float)lo max:(float)hi {
    UISlider *slider = [UISlider new];
    slider.accessibilityLabel = text;
    slider.minimumValue = lo;
    slider.maximumValue = hi;
    [slider addTarget:self action:@selector(adjust:) forControlEvents:UIControlEventValueChanged];
    [_panel addSubview:slider];
    return slider;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect safe = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    BOOL low = safe.size.height < 500 && safe.size.width >= 700;
    CGFloat w = MIN(low ? 700 : 500, safe.size.width - 16);
    CGFloat h = low ? 98 : 158;
    CGFloat y = _atBottom ? CGRectGetMaxY(safe) - h - 8 : CGRectGetMinY(safe) + 8;
    _panel.frame = CGRectMake(CGRectGetMidX(safe) - w/2, y, w, h);
    if (low) {
        _cancel.frame = CGRectMake(6, 3, 60, 44);
        _title.frame = CGRectMake(70, 3, 130, 44);
        _scope.frame = CGRectMake(206, 9, w-446, 32);
        _restore.frame = CGRectMake(w-234, 3, 78, 44);
        _flip.frame = CGRectMake(w-152, 3, 78, 44);
        _save.frame = CGRectMake(w-70, 7, 60, 36);
        _sizeCaption.frame = CGRectMake(16, 50, 92, 44);
        _size.frame = CGRectMake(112, 50, w/2-128, 44);
        _alphaCaption.frame = CGRectMake(w/2+8, 50, 100, 44);
        _alpha.frame = CGRectMake(w/2+112, 50, w/2-128, 44);
        return;
    }
    _cancel.frame = CGRectMake(6, 3, 60, 44);
    _title.frame = CGRectMake(70, 3, w-140, 44);
    _save.frame = CGRectMake(w-70, 7, 60, 36);
    _restore.frame = CGRectMake(5, 45, 78, 44);
    _scope.frame = CGRectMake(90, 51, w-180, 32);
    _flip.frame = CGRectMake(w-83, 45, 78, 44);
    CGFloat half = w/2 - 32;
    _sizeCaption.frame = CGRectMake(20, 92, half, 18);
    _alphaCaption.frame = CGRectMake(w/2+12, 92, half, 18);
    _size.frame = CGRectMake(20, 109, half, 44);
    _alpha.frame = CGRectMake(w/2+12, 109, half, 44);
}

- (void)flip {
    _atBottom = !_atBottom;
    [_flip setTitle:(_atBottom ? @"移到顶部" : @"移到底部") forState:UIControlStateNormal];
    [self setNeedsLayout];
}

- (void)cancel { _finish(NO); }
- (void)save { _finish(YES); }
- (void)restore {
    [_pad resetPage:_pad->portrait];
    [self.superview setNeedsLayout];
}

- (NSRange)selection {
    if (_scope.selectedSegmentIndex == 1) {
        if (_selected <= B_Y) return NSMakeRange(B_A, 4);
        if (_selected >= B_LEFT && _selected <= B_DOWN) return NSMakeRange(B_LEFT, 4);
    }
    return NSMakeRange(_selected, 1);
}

- (void)sync {
    if (!CGRectEqualToRect(_lastArea, _pad->area)) {
        _lastArea = _pad->area;
        _drag = nil;
    }
    NSRange selection = self.selection;
    _scope.enabled = _selected <= B_Y || (_selected >= B_LEFT && _selected <= B_DOWN);
    NSString *name = PJDNames[[_pad button:_selected]];
    if (selection.length == 4) name = _selected <= B_Y ? @"符号键组" : @"方向键组";
    _title.text = [NSString stringWithFormat:@"%@ · 拖动%@", _pad->portrait ? @"竖屏" : @"横屏", name];
    PJDPlacement item = _pad->pages[_pad->portrait][_selected];
    if (!_size.tracking) _size.value = item.scale*100;
    if (!_alpha.tracking) _alpha.value = item.opacity*100;
    _sizeCaption.text = [NSString stringWithFormat:@"大小  %.0f%%", item.scale*100];
    _alphaCaption.text = [NSString stringWithFormat:@"不透明度  %.0f%%", item.opacity*100];
    UIBezierPath *outline = [UIBezierPath bezierPath];
    for (NSUInteger b = selection.location; b < NSMaxRange(selection); ++b) {
        PJDTarget t = _pad->targets[b];
        CGFloat r = t.radius+4;
        [outline appendPath:[UIBezierPath bezierPathWithOvalInRect:
            CGRectMake(t.center.x-r, t.center.y-r, 2*r, 2*r)]];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _focus.path = outline.CGPath;
    [CATransaction commit];
}

- (void)adjust:(UISlider *)sender {
    NSRange selection = self.selection;
    PJDPlacement *page = _pad->pages[_pad->portrait];
    CGFloat value = round(sender.value) / 100;
    if (sender == _size && selection.length > 1) {
        // Scale distances along with the key caps so the diamond keeps its shape.
        CGPoint center = CGPointZero;
        for (NSUInteger i = selection.location; i < NSMaxRange(selection); ++i) {
            CGPoint p = _pad->targets[i].center;
            center.x += p.x / selection.length;
            center.y += p.y / selection.length;
        }
        CGFloat ratio = value / page[_selected].scale;
        [self moveSelectionBy:CGPointZero around:center factor:ratio scale:value];
        return;
    }
    for (NSUInteger b = selection.location; b < NSMaxRange(selection); ++b) {
        if (sender == _size) page[b].scale = value;
        else page[b].opacity = value;
    }
    [self.superview setNeedsLayout];
    [self.superview layoutIfNeeded];
}

- (void)moveSelectionBy:(CGPoint)delta around:(CGPoint)pivot factor:(CGFloat)ratio scale:(CGFloat)scale {
    NSRange range = self.selection;
    CGRect area = _pad->area;
    CGPoint points[4];
    CGRect frame = CGRectNull;
    for (NSUInteger i = 0; i < range.length; ++i) {
        int b = (int)(range.location + i);
        PJDTarget t = _pad->targets[b];
        CGFloat r = scale ? MAX(22, pjdBaseRadius(b)*_pad->unit*scale*1.23) : t.hit;
        CGPoint c = CGPointMake(pivot.x + (t.center.x-pivot.x)*ratio,
                                pivot.y + (t.center.y-pivot.y)*ratio);
        frame = CGRectUnion(frame, CGRectMake(c.x-r, c.y-r, 2*r, 2*r));
        points[i] = c;
    }
    if (frame.size.width > area.size.width || frame.size.height > area.size.height) {
        _size.value = _pad->pages[_pad->portrait][_selected].scale*100;
        return;
    }
    delta.x = pjdBound(delta.x, CGRectGetMinX(area)-CGRectGetMinX(frame), CGRectGetMaxX(area)-CGRectGetMaxX(frame));
    delta.y = pjdBound(delta.y, CGRectGetMinY(area)-CGRectGetMinY(frame), CGRectGetMaxY(area)-CGRectGetMaxY(frame));
    for (NSUInteger i = 0; i < range.length; ++i) {
        PJDPlacement *item = &_pad->pages[_pad->portrait][range.location + i];
        item->x = (points[i].x + delta.x - area.origin.x)/area.size.width;
        item->y = (points[i].y + delta.y - area.origin.y)/area.size.height;
        if (scale) item->scale = scale;
    }
    [self.superview setNeedsLayout];
    [self.superview layoutIfNeeded];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    int b = [_pad nearest:[touch locationInView:self]];
    if (b < 0) return;
    _selected = b;
    _drag = touch;
    _last = [touch locationInView:self];
    [self sync];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_drag || ![touches containsObject:_drag]) return;
    CGPoint p = [_drag locationInView:self];
    [self moveSelectionBy:CGPointMake(p.x-_last.x, p.y-_last.y) around:CGPointZero factor:1 scale:0];
    _last = p;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { _drag = nil; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { _drag = nil; }
@end
