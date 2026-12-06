#import "MGFont.h"

static CGFloat MGFontBaseSize(MGFontStyle style) {
    switch (style) {
    case MGFontStyleLargeTitle: return 34.0;
    case MGFontStyleTitle1: return 28.0;
    case MGFontStyleTitle2: return 22.0;
    case MGFontStyleTitle3: return 20.0;
    case MGFontStyleBody: return 17.0;
    case MGFontStyleCallout: return 16.0;
    case MGFontStyleSubheadline: return 15.0;
    case MGFontStyleFootnote: return 13.0;
    case MGFontStyleCaption1: return 12.0;
    case MGFontStyleCaption2: return 11.0;
    case MGFontStyleBadge: return 10.0;
    }
    return 17.0;
}

static UIFontTextStyle MGFontTextStyle(MGFontStyle style) {
    switch (style) {
    case MGFontStyleLargeTitle: return UIFontTextStyleLargeTitle;
    case MGFontStyleTitle1: return UIFontTextStyleTitle1;
    case MGFontStyleTitle2: return UIFontTextStyleTitle2;
    case MGFontStyleTitle3: return UIFontTextStyleTitle3;
    case MGFontStyleBody: return UIFontTextStyleBody;
    case MGFontStyleCallout: return UIFontTextStyleCallout;
    case MGFontStyleSubheadline: return UIFontTextStyleSubheadline;
    case MGFontStyleFootnote: return UIFontTextStyleFootnote;
    case MGFontStyleCaption1: return UIFontTextStyleCaption1;
    case MGFontStyleCaption2:
    case MGFontStyleBadge: return UIFontTextStyleCaption2;
    }
    return UIFontTextStyleBody;
}

static UIFontMetrics *MGFontMetrics(MGFontStyle style) {
    return [UIFontMetrics metricsForTextStyle:MGFontTextStyle(style)];
}

// The cap is what `value` scales to at xxxLarge on this style's curve. Fonts
// carry it as maximumPointSize, so it holds across live updates too.
static CGFloat MGFontCappedValue(MGFontStyle style, CGFloat value) {
    static UITraitCollection *capTraits;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        capTraits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:UIContentSizeCategoryExtraExtraExtraLarge];
    });
    return [MGFontMetrics(style) scaledValueForValue:value compatibleWithTraitCollection:capTraits];
}

@implementation MGFont

+ (UIFont *)scaledFont:(UIFont *)font forStyle:(MGFontStyle)style {
    if (!font)
        font = [UIFont systemFontOfSize:MGFontBaseSize(style)];
    CGFloat cap = MGFontCappedValue(style, font.pointSize);
    return [MGFontMetrics(style) scaledFontForFont:font maximumPointSize:cap];
}

+ (UIFont *)fontForStyle:(MGFontStyle)style {
    return [self fontForStyle:style weight:UIFontWeightRegular];
}

+ (UIFont *)fontForStyle:(MGFontStyle)style weight:(UIFontWeight)weight {
    return [self scaledFont:[UIFont systemFontOfSize:MGFontBaseSize(style) weight:weight] forStyle:style];
}

+ (UIFont *)italicFontForStyle:(MGFontStyle)style {
    return [self scaledFont:[UIFont italicSystemFontOfSize:MGFontBaseSize(style)] forStyle:style];
}

+ (UIFont *)monospacedDigitFontForStyle:(MGFontStyle)style weight:(UIFontWeight)weight {
    return [self scaledFont:[UIFont monospacedDigitSystemFontOfSize:MGFontBaseSize(style) weight:weight] forStyle:style];
}

+ (UIFont *)monospacedFontForStyle:(MGFontStyle)style weight:(UIFontWeight)weight {
    return [self scaledFont:[UIFont monospacedSystemFontOfSize:MGFontBaseSize(style) weight:weight] forStyle:style];
}

+ (CGFloat)basePointSizeForStyle:(MGFontStyle)style {
    return MGFontBaseSize(style);
}

+ (CGFloat)scaledValue:(CGFloat)value forStyle:(MGFontStyle)style {
    CGFloat scaled = [MGFontMetrics(style) scaledValueForValue:value];
    return MIN(scaled, MGFontCappedValue(style, value));
}

+ (CGFloat)lineGrowthForStyle:(MGFontStyle)style {
    UIFont *font = [self fontForStyle:style];
    if (font.pointSize <= 0.0)
        return 0.0;
    // Line height is proportional to point size within one face, so the default
    // line height is the current one scaled back to the base size.
    CGFloat baseLineHeight = font.lineHeight * (MGFontBaseSize(style) / font.pointSize);
    return MAX(0.0, ceil(font.lineHeight - baseLineHeight));
}

+ (void)apply:(UIFont *)font to:(id)view {
    if (!view || !font)
        return;
    if ([view isKindOfClass:[UIButton class]]) {
        UILabel *label = ((UIButton *)view).titleLabel;
        label.font = font;
        label.adjustsFontForContentSizeCategory = YES;
        return;
    }
    if ([view respondsToSelector:@selector(setFont:)])
        [view setFont:font];
    if ([view conformsToProtocol:@protocol(UIContentSizeCategoryAdjusting)])
        ((id<UIContentSizeCategoryAdjusting>)view).adjustsFontForContentSizeCategory = YES;
}

@end
