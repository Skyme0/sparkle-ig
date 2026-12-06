// MGSwitch — a UISwitch subclass that keeps its on-tint and thumb-tint matched
// to the MartyGram palette across trait/appearance changes (light/dark, app
// becoming active, window changes). Color application is re-scheduled shortly
// after state changes because the system can reset tints mid-animation,
// particularly with the iOS 26 Liquid Glass switch styling.
#import "MGSwitch.h"

#import "../../Utils.h"

@implementation MGSwitch

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self mg_commonInit];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self mg_commonInit];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self mg_applyColors];
    [self mg_scheduleColorRefresh];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self mg_applyColors];
    [self mg_scheduleColorRefresh];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self mg_applyColors];
}

- (void)setOn:(BOOL)on {
    [super setOn:on];
    [self mg_applyColors];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    [super setOn:on animated:animated];
    [self mg_applyColors];
    [self mg_scheduleColorRefresh];
}

- (void)mg_commonInit {
    [self mg_applyColors];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(mg_applyColors)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

- (UITraitCollection *)mg_effectiveTraitCollection {
    UITraitCollection *windowTraits = self.window.traitCollection;
    if (windowTraits.userInterfaceStyle != UIUserInterfaceStyleUnspecified) {
        return windowTraits;
    }
    return self.traitCollection;
}

- (void)mg_applyColors {
    UITraitCollection *traits = [self mg_effectiveTraitCollection];
    self.onTintColor = [MGUtils MGColor_SettingsSwitchOnTintForTraitCollection:traits];
    self.thumbTintColor = [MGUtils MGColor_SettingsSwitchThumbTintForTraitCollection:traits];
}

- (void)mg_scheduleColorRefresh {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf mg_applyColors];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf mg_applyColors];
    });
}

@end
