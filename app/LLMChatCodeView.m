//
//  LLMChatCodeView.m
//  AOK-Workstation
//
//  See LLMChatCodeView.h.
//

#import "LLMChatCodeView.h"

// A tile covers this many lines, and this many points across. At 2x a tile is
// about 5 MB, and only the ones on screen exist.
static const NSInteger kISHLLMCodeTileLines = 32;
static const CGFloat kISHLLMCodeTileWidth = 512.0;

static void *const kISHLLMCodeScrollContext = (void *) &kISHLLMCodeScrollContext;

@class ISHLLMCodeTile;

@interface ISHLLMCodeTextView ()
- (void)drawTile:(ISHLLMCodeTile *)tile;
@end

@interface ISHLLMCodeTile : UIView
@property (nonatomic) NSInteger row;    // first line / kISHLLMCodeTileLines
@property (nonatomic) NSInteger column; // left edge / kISHLLMCodeTileWidth
@property (nonatomic, weak) ISHLLMCodeTextView *owner;
@end

@implementation ISHLLMCodeTile
- (void)drawRect:(CGRect)rect {
    (void) rect;
    [self.owner drawTile:self];
}
@end

@implementation ISHLLMCodeTextView {
    NSString *_code;
    UIFont *_font;
    UIColor *_color;
    NSDictionary<NSAttributedStringKey, id> *_attributes;
    CGFloat _characterWidth;
    CGFloat _lineHeight;
    NSArray<NSString *> *_lines;
    NSArray<NSNumber *> *_plain;  // per line: every character is _characterWidth wide
    NSArray<NSNumber *> *_widths; // per line
    CGSize _contentSize;
    NSMutableDictionary<NSString *, ISHLLMCodeTile *> *_tiles; // "row,column" -> on screen
    NSMutableArray<ISHLLMCodeTile *> *_spareTiles;
    NSMutableArray<UIScrollView *> *_watchedScrollViews;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _tiles = [NSMutableDictionary dictionary];
        _spareTiles = [NSMutableArray array];
        _watchedScrollViews = [NSMutableArray array];
        _lines = @[];
        _plain = @[];
        _widths = @[];
        self.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitStaticText;
        [self setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
        [self setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
    }
    return self;
}

- (void)dealloc {
    [self stopWatchingScrollViews];
}

- (NSString *)accessibilityLabel {
    return _code;
}

- (CGSize)intrinsicContentSize {
    return _contentSize;
}

#pragma mark - Text

// Every character takes the same width, so a line's width and the part of it
// a tile shows can be worked out without laying the line out.
static BOOL ISHLLMLineIsPlain(NSString *line) {
    NSUInteger length = line.length;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [line characterAtIndex:i];
        if (c < 0x20 || c > 0x7e)
            return NO;
    }
    return YES;
}

- (void)setCode:(NSString *)code font:(UIFont *)font color:(UIColor *)color {
    BOOL sameStyle = [font isEqual:_font] && [color isEqual:_color];
    if (sameStyle && [code isEqualToString:_code])
        return;
    if (!sameStyle) {
        _font = font;
        _color = color;
        _attributes = @{NSFontAttributeName: font, NSForegroundColorAttributeName: color};
        _characterWidth = [@"0" sizeWithAttributes:_attributes].width;
        _lineHeight = round(font.lineHeight * 2.0) / 2.0; // on a pixel, so tiles meet
    }
    _code = [code copy];

    NSArray<NSString *> *lines = [_code componentsSeparatedByString:@"\n"];
    NSUInteger kept = 0; // leading lines that are as they were
    if (sameStyle) {
        NSUInteger limit = MIN(lines.count, _lines.count);
        while (kept < limit && [lines[kept] isEqualToString:_lines[kept]])
            kept++;
    }
    NSMutableArray<NSNumber *> *plain = [[_plain subarrayWithRange:NSMakeRange(0, kept)] mutableCopy];
    NSMutableArray<NSNumber *> *widths = [[_widths subarrayWithRange:NSMakeRange(0, kept)] mutableCopy];
    for (NSUInteger i = kept; i < lines.count; i++) {
        BOOL isPlain = ISHLLMLineIsPlain(lines[i]);
        [plain addObject:@(isPlain)];
        [widths addObject:@(isPlain ? lines[i].length * _characterWidth : [lines[i] sizeWithAttributes:_attributes].width)];
    }
    _lines = lines;
    _plain = plain;
    _widths = widths;

    CGFloat width = 0;
    for (NSNumber *lineWidth in _widths)
        width = MAX(width, lineWidth.doubleValue);
    CGSize size = CGSizeMake(ceil(width), _lineHeight * _lines.count);
    if (!CGSizeEqualToSize(size, _contentSize)) {
        _contentSize = size;
        [self invalidateIntrinsicContentSize];
    }
    for (ISHLLMCodeTile *tile in _tiles.allValues) {
        if ((tile.row + 1) * kISHLLMCodeTileLines > (NSInteger) kept)
            [tile setNeedsDisplay];
    }
    [self setNeedsLayout];
}

#pragma mark - Tiles

// The part of this view that can be seen: what every view around it that
// clips lets through.
- (CGRect)visibleRect {
    if (self.window == nil)
        return CGRectNull;
    CGRect visible = self.bounds;
    for (UIView *view = self.superview; view != nil; view = view.superview) {
        if (view.hidden)
            return CGRectNull;
        if (view.clipsToBounds || view == self.window)
            visible = CGRectIntersection(visible, [self convertRect:view.bounds fromView:view]);
        if (CGRectIsEmpty(visible))
            return CGRectNull;
    }
    return visible;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect visible = [self visibleRect];
    NSMutableSet<NSString *> *wanted = [NSMutableSet set];
    CGFloat tileHeight = _lineHeight * kISHLLMCodeTileLines;
    if (!CGRectIsNull(visible) && tileHeight > 0) {
        NSInteger firstRow = (NSInteger) floor(CGRectGetMinY(visible) / tileHeight);
        NSInteger lastRow = (NSInteger) ceil(CGRectGetMaxY(visible) / tileHeight) - 1;
        NSInteger firstColumn = (NSInteger) floor(CGRectGetMinX(visible) / kISHLLMCodeTileWidth);
        NSInteger lastColumn = (NSInteger) ceil(CGRectGetMaxX(visible) / kISHLLMCodeTileWidth) - 1;
        for (NSInteger row = MAX(firstRow, 0); row <= lastRow; row++) {
            for (NSInteger column = MAX(firstColumn, 0); column <= lastColumn; column++)
                [wanted addObject:[NSString stringWithFormat:@"%ld,%ld", (long) row, (long) column]];
        }
    }
    for (NSString *key in _tiles.allKeys) {
        if ([wanted containsObject:key])
            continue;
        ISHLLMCodeTile *tile = _tiles[key];
        [_tiles removeObjectForKey:key];
        [tile removeFromSuperview];
        // A spare keeps its surface, so only a few are kept.
        if (_spareTiles.count < 4)
            [_spareTiles addObject:tile];
    }
    for (NSString *key in wanted) {
        NSArray<NSString *> *parts = [key componentsSeparatedByString:@","];
        NSInteger row = parts[0].integerValue, column = parts[1].integerValue;
        ISHLLMCodeTile *tile = _tiles[key];
        BOOL fresh = tile == nil;
        if (fresh) {
            tile = _spareTiles.lastObject;
            if (tile != nil)
                [_spareTiles removeLastObject];
            else
                tile = [ISHLLMCodeTile new];
            tile.owner = self;
            tile.row = row;
            tile.column = column;
            tile.opaque = NO;
            tile.backgroundColor = UIColor.clearColor;
            tile.userInteractionEnabled = NO;
            _tiles[key] = tile;
            [self addSubview:tile];
        }
        CGRect frame = CGRectMake(column * kISHLLMCodeTileWidth, row * tileHeight, kISHLLMCodeTileWidth, tileHeight);
        if (fresh || !CGRectEqualToRect(tile.frame, frame)) {
            tile.frame = frame;
            [tile setNeedsDisplay];
        }
    }
}

- (void)drawTile:(ISHLLMCodeTile *)tile {
    NSUInteger first = (NSUInteger) (tile.row * kISHLLMCodeTileLines);
    NSUInteger end = MIN(first + (NSUInteger) kISHLLMCodeTileLines, _lines.count);
    CGFloat left = tile.column * kISHLLMCodeTileWidth;
    for (NSUInteger i = first; i < end; i++) {
        if (_widths[i].doubleValue <= left)
            continue;
        NSString *line = _lines[i];
        CGFloat x = -left;
        if (_plain[i].boolValue && _characterWidth > 0) {
            // Only the characters this tile shows: a line can be very long.
            NSUInteger from = (NSUInteger) floor(left / _characterWidth);
            NSUInteger count = (NSUInteger) ceil(kISHLLMCodeTileWidth / _characterWidth) + 2;
            if (from >= line.length)
                continue;
            line = [line substringWithRange:NSMakeRange(from, MIN(count, line.length - from))];
            x = from * _characterWidth - left;
        }
        [line drawAtPoint:CGPointMake(x, (i - first) * _lineHeight) withAttributes:_attributes];
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    // The colour may be one that differs in the dark.
    for (ISHLLMCodeTile *tile in _tiles.allValues)
        [tile setNeedsDisplay];
}

#pragma mark - Scrolling

// Anything that moves this view under what clips it shows up as a change to a
// scroll view around it: its offset, or its content size when another row
// grows.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self stopWatchingScrollViews];
    if (self.window != nil) {
        for (UIView *view = self.superview; view != nil; view = view.superview) {
            if (![view isKindOfClass:UIScrollView.class])
                continue;
            [view addObserver:self forKeyPath:@"contentOffset" options:0 context:kISHLLMCodeScrollContext];
            [view addObserver:self forKeyPath:@"contentSize" options:0 context:kISHLLMCodeScrollContext];
            [_watchedScrollViews addObject:(UIScrollView *) view];
        }
    }
    [self setNeedsLayout];
}

- (void)stopWatchingScrollViews {
    for (UIScrollView *scrollView in _watchedScrollViews) {
        [scrollView removeObserver:self forKeyPath:@"contentOffset" context:kISHLLMCodeScrollContext];
        [scrollView removeObserver:self forKeyPath:@"contentSize" context:kISHLLMCodeScrollContext];
    }
    [_watchedScrollViews removeAllObjects];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change context:(void *)context {
    if (context != kISHLLMCodeScrollContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    [self setNeedsLayout];
}

@end
