#import <objc/runtime.h>
#import <substrate.h>

#include "../../../modules/MGSideloadFix/fishhook/fishhook.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"

typedef BOOL (*MG_BOOL_MSG)(id self, SEL _cmd);
typedef void (*MG_VOID_MSG)(id self, SEL _cmd);
typedef void (*MG_SET_CGFLOAT_MSG)(id self, SEL _cmd, CGFloat value);

static BOOL MGIsLiquidGlassEnabled(void) {
    return [MGUtils mg_isLiquidGlassEffectivelyEnabled];
}

// MARK: - Experiment-helper overrides (IG 433+)
//
// On 433+ the real per-account gate is
// IGLiquidGlassExperimentHelper.IGLiquidGlassNavigationExperimentHelper, which
// exposes @objc override setters (overrideIsEnabled: etc.). Driving these is
// IG's own QE-override path and propagates consistently to the nav chrome /
// follow button, unlike swizzling individual getters.

static Class MGLiquidGlassNavHelperClass(void) {
    Class c = objc_getClass("_TtC29IGLiquidGlassExperimentHelper39IGLiquidGlassNavigationExperimentHelper");
    if (!c)
        c = NSClassFromString(@"IGLiquidGlassExperimentHelper.IGLiquidGlassNavigationExperimentHelper");
    return c;
}

static id MGLiquidGlassSharedSingleton(Class cls) {
    if (cls && [cls respondsToSelector:@selector(shared)]) {
        return ((id (*)(id, SEL))objc_msgSend)(cls, @selector(shared));
    }
    return nil;
}

// Calls a "-(void)overrideXxx:" setter, adapting to whether the first argument
// is a scalar BOOL or a boxed object (Bool? bridges to NSNumber *).
static void MGLiquidGlassCallOverrideBool(id target, SEL sel, BOOL value) {
    if (!target || ![target respondsToSelector:sel])
        return;
    Method m = class_getInstanceMethod([target class], sel);
    char argType[16] = {0};
    if (m)
        method_getArgumentType(m, 2, argType, sizeof(argType));
    if (argType[0] == '@') {
        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, @(value));
    } else {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(target, sel, value);
    }
}

// Force the navigation Liquid Glass experiment on, matching the gate values
// observed on a server-enabled account (isEnabled=YES, everything else left at
// its natural value).
extern "C" void MGApplyLiquidGlassExperimentOverridesIfEnabled(void) {
    if (!MGIsLiquidGlassEnabled())
        return;
    id nav = MGLiquidGlassSharedSingleton(MGLiquidGlassNavHelperClass());
    if (!nav) {
        MGLog(@"LiquidGlass", @"NavExperimentHelper unavailable; override skipped");
        return;
    }
    MGLiquidGlassCallOverrideBool(nav, @selector(overrideIsEnabled:), YES);
    MGLog(@"LiquidGlass", @"Applied NavExperimentHelper overrideIsEnabled:YES");
}

// MARK: - UIScrollEdgeEffect declaration
@interface UIScrollEdgeEffect : NSObject
+ (void)hide;
- (BOOL)ig_isHidden;
- (void)ig_setIsHidden:(BOOL)hidden;
@end

// MARK: - Native button experiment

static MG_BOOL_MSG orig_swizzleToggle_isEnabled;
static BOOL hook_swizzleToggle_isEnabled(id self, SEL _cmd) {
    return MGIsLiquidGlassEnabled() ? YES : (orig_swizzleToggle_isEnabled ? orig_swizzleToggle_isEnabled(self, _cmd) : NO);
}

static MG_BOOL_MSG orig_navigationExperiment_isEnabled;
static BOOL hook_navigationExperiment_isEnabled(id self, SEL _cmd) {
    return MGIsLiquidGlassEnabled() ? YES : (orig_navigationExperiment_isEnabled ? orig_navigationExperiment_isEnabled(self, _cmd) : NO);
}

static MG_BOOL_MSG orig_navigationExperiment_isHomeFeedHeaderEnabled;
static BOOL hook_navigationExperiment_isHomeFeedHeaderEnabled(id self, SEL _cmd) {
    return MGIsLiquidGlassEnabled() ? YES : (orig_navigationExperiment_isHomeFeedHeaderEnabled ? orig_navigationExperiment_isHomeFeedHeaderEnabled(self, _cmd) : NO);
}

// MARK: - Native surface feature symbols

static BOOL (*orig_IGFloatingTabBarEnabled)(void);
static BOOL (*orig_IGTabBarDynamicSizingEnabled)(void);
static BOOL (*orig_IGTabBarEnhancedDynamicSizingEnabled)(void);
static BOOL (*orig_IGTabBarHomecomingWithFloatingTabEnabled)(void);
static BOOL (*orig_IGTabBarViewPointFixEnabled)(void);
static NSInteger (*orig_IGTabBarStyleForLauncherSet)(NSInteger launcherSet);

#define MG_LIQUID_GLASS_BOOL_FISHHOOK(name)                                         \
    static BOOL hook_##name(void) {                                                  \
        return MGIsLiquidGlassEnabled() ? YES : (orig_##name ? orig_##name() : NO); \
    }

MG_LIQUID_GLASS_BOOL_FISHHOOK(IGFloatingTabBarEnabled)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarDynamicSizingEnabled)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarEnhancedDynamicSizingEnabled)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarHomecomingWithFloatingTabEnabled)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarViewPointFixEnabled)

static NSInteger hook_IGTabBarStyleForLauncherSet(NSInteger launcherSet) {
    return MGIsLiquidGlassEnabled() ? 1 : (orig_IGTabBarStyleForLauncherSet ? orig_IGTabBarStyleForLauncherSet(launcherSet) : launcherSet);
}

// MARK: - Tab bar scroll state

typedef NS_ENUM(NSInteger, MGLiquidGlassTabBarMode) {
    MGLiquidGlassTabBarModeDefault = 0,
    MGLiquidGlassTabBarModeFixed,
    MGLiquidGlassTabBarModeHide,
};

static MGLiquidGlassTabBarMode MGCurrentLiquidGlassTabBarMode(void) {
    NSString *mode = [MGUtils getStringPref:kMGPrefInterfaceLiquidGlassTabBarMode];
    if ([mode isEqualToString:@"fixed"])
        return MGLiquidGlassTabBarModeFixed;
    if ([mode isEqualToString:@"hide"])
        return MGLiquidGlassTabBarModeHide;
    return MGLiquidGlassTabBarModeDefault;
}

static const void *kMGLiquidGlassTabBarHiddenKey = &kMGLiquidGlassTabBarHiddenKey;

static void MGApplyLiquidGlassTabBarHiddenState(UIView *bar, BOOL hidden) {
    NSNumber *current = objc_getAssociatedObject(bar, kMGLiquidGlassTabBarHiddenKey);
    if (current && current.boolValue == hidden)
        return;
    objc_setAssociatedObject(bar, kMGLiquidGlassTabBarHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGFloat dropY = CGRectGetHeight(bar.bounds) + 40.0;
    [UIView animateWithDuration:0.28
                          delay:0.0
         usingSpringWithDamping:0.9
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
                         bar.transform = hidden ? CGAffineTransformMakeTranslation(0.0, dropY) : CGAffineTransformIdentity;
                         bar.alpha = hidden ? 0.0 : 1.0;
                     }
                     completion:nil];
}

static void (*orig_tabBar_setScaleProgress)(id self, SEL _cmd, double progress);
static void hook_tabBar_setScaleProgress(id self, SEL _cmd, double progress) {
    MGLiquidGlassTabBarMode mode = MGIsLiquidGlassEnabled() ? MGCurrentLiquidGlassTabBarMode() : MGLiquidGlassTabBarModeDefault;
    if (mode == MGLiquidGlassTabBarModeFixed) {
        MGApplyLiquidGlassTabBarHiddenState((UIView *)self, NO);
        progress = 0.0;
    } else if (mode == MGLiquidGlassTabBarModeHide) {
        MGApplyLiquidGlassTabBarHiddenState((UIView *)self, progress > 0.05);
        progress = 0.0;
    } else {
        MGApplyLiquidGlassTabBarHiddenState((UIView *)self, NO);
    }
    if (orig_tabBar_setScaleProgress)
        orig_tabBar_setScaleProgress(self, _cmd, progress);
}

static void (*orig_tabBar_scaleDownWithInteraction)(id self, SEL _cmd, id interaction);
static void hook_tabBar_scaleDownWithInteraction(id self, SEL _cmd, id interaction) {
    MGLiquidGlassTabBarMode mode = MGIsLiquidGlassEnabled() ? MGCurrentLiquidGlassTabBarMode() : MGLiquidGlassTabBarModeDefault;
    if (mode != MGLiquidGlassTabBarModeDefault)
        return;
    if (orig_tabBar_scaleDownWithInteraction)
        orig_tabBar_scaleDownWithInteraction(self, _cmd, interaction);
}

// MARK: - Direct inbox separator workaround

static Class MGDirectInboxNavigationHeaderViewClass(void) {
    Class cls = objc_getClass("IGDirectInboxNavigationHeaderView");
    if (!cls) {
        cls = objc_getClass("IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView");
    }
    return cls;
}

static UIView *MGDirectInboxHeaderSeparatorView(id headerView) {
    if (![headerView isKindOfClass:UIView.class])
        return nil;

    NSArray<UIView *> *subviews = [(UIView *)headerView subviews];
    if (subviews.count <= 1)
        return nil;

    UIView *candidate = subviews[1];
    if (![candidate isKindOfClass:UIView.class])
        return nil;

    CGFloat height = MAX(candidate.bounds.size.height, candidate.frame.size.height);
    return (subviews.count == 2 || height <= 3.0) ? candidate : nil;
}

static void MGRemoveDirectInboxHeaderSeparator(id headerView) {
    if (!MGIsLiquidGlassEnabled())
        return;
    UIView *separator = MGDirectInboxHeaderSeparatorView(headerView);
    separator.alpha = 0.0;
    separator.hidden = YES;
    [separator removeFromSuperview];
}

static MG_VOID_MSG orig_directInboxHeader_layoutSubviews;
static void hook_directInboxHeader_layoutSubviews(id self, SEL _cmd) {
    if (orig_directInboxHeader_layoutSubviews)
        orig_directInboxHeader_layoutSubviews(self, _cmd);
    MGRemoveDirectInboxHeaderSeparator(self);
}

static MG_VOID_MSG orig_directInboxHeader_didMoveToWindow;
static void hook_directInboxHeader_didMoveToWindow(id self, SEL _cmd) {
    if (orig_directInboxHeader_didMoveToWindow)
        orig_directInboxHeader_didMoveToWindow(self, _cmd);
    MGRemoveDirectInboxHeaderSeparator(self);
}

static MG_SET_CGFLOAT_MSG orig_directInboxHeader_setSeparatorAlpha;
static void hook_directInboxHeader_setSeparatorAlpha(id self, SEL _cmd, CGFloat alpha) {
    if (orig_directInboxHeader_setSeparatorAlpha) {
        orig_directInboxHeader_setSeparatorAlpha(self, _cmd, MGIsLiquidGlassEnabled() ? 0.0 : alpha);
    }
    MGRemoveDirectInboxHeaderSeparator(self);
}

static void MGHookInstanceMethodIfPresent(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (cls && class_getInstanceMethod(cls, selector)) {
        MSHookMessageEx(cls, selector, replacement, original);
    }
}

extern "C" void MGInstallLiquidGlassHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // The tab bar reshape (floating pill) is shape-only and works on any
        // iOS — the tab bar experiment gates just change the bar's layout, not
        // its material. These always install when the pref is on.
        int result = rebind_symbols((struct rebinding[]){
                                        {"IGFloatingTabBarEnabled", (void *)hook_IGFloatingTabBarEnabled, (void **)&orig_IGFloatingTabBarEnabled},
                                        {"IGTabBarDynamicSizingEnabled", (void *)hook_IGTabBarDynamicSizingEnabled, (void **)&orig_IGTabBarDynamicSizingEnabled},
                                        {"IGTabBarEnhancedDynamicSizingEnabled", (void *)hook_IGTabBarEnhancedDynamicSizingEnabled, (void **)&orig_IGTabBarEnhancedDynamicSizingEnabled},
                                        {"IGTabBarHomecomingWithFloatingTabEnabled", (void *)hook_IGTabBarHomecomingWithFloatingTabEnabled, (void **)&orig_IGTabBarHomecomingWithFloatingTabEnabled},
                                        {"IGTabBarViewPointFixEnabled", (void *)hook_IGTabBarViewPointFixEnabled, (void **)&orig_IGTabBarViewPointFixEnabled},
                                        {"IGTabBarStyleForLauncherSet", (void *)hook_IGTabBarStyleForLauncherSet, (void **)&orig_IGTabBarStyleForLauncherSet},
                                    },
                                    6);
        MGLog(@"LiquidGlass", @"Surface fishhook result=%d", result);

        Class cls = objc_getClass("IGLiquidGlassInteractiveTabBar");
        MGHookInstanceMethodIfPresent(cls, @selector(setScaleProgress:), (IMP)hook_tabBar_setScaleProgress, (IMP *)&orig_tabBar_setScaleProgress);
        MGHookInstanceMethodIfPresent(cls, @selector(scaleDownWithInteraction:), (IMP)hook_tabBar_scaleDownWithInteraction, (IMP *)&orig_tabBar_scaleDownWithInteraction);

        // The remaining hooks force IG's Liquid Glass *material* onto the nav
        // chrome — back / Follow buttons, profile tab chips, feed header, DM
        // inbox header. iOS 18 and lower can't render that material, so these
        // would leave those controls as barely-visible translucent blobs. Only
        // install them where the glass material actually exists (iOS 26+); on
        // older systems the pref means "Pill-Shaped Tab Bar", nothing more.
        if (!SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0")) {
            MGLog(@"LiquidGlass", @"Pre-iOS 26: tab bar pill only, skipping chrome glass hooks");
            return;
        }

        cls = objc_getClass("IGLiquidGlassSwizzle.IGLiquidGlassSwizzleToggle");
        MGHookInstanceMethodIfPresent(cls, @selector(isEnabled), (IMP)hook_swizzleToggle_isEnabled, (IMP *)&orig_swizzleToggle_isEnabled);

        cls = objc_getClass("IGLiquidGlassExperimentHelper.IGLiquidGlassNavigationExperimentHelper");
        MGHookInstanceMethodIfPresent(cls, @selector(isEnabled), (IMP)hook_navigationExperiment_isEnabled, (IMP *)&orig_navigationExperiment_isEnabled);
        MGHookInstanceMethodIfPresent(cls, @selector(isHomeFeedHeaderEnabled), (IMP)hook_navigationExperiment_isHomeFeedHeaderEnabled, (IMP *)&orig_navigationExperiment_isHomeFeedHeaderEnabled);

        cls = MGDirectInboxNavigationHeaderViewClass();
        MGHookInstanceMethodIfPresent(cls, @selector(layoutSubviews), (IMP)hook_directInboxHeader_layoutSubviews, (IMP *)&orig_directInboxHeader_layoutSubviews);
        MGHookInstanceMethodIfPresent(cls, @selector(didMoveToWindow), (IMP)hook_directInboxHeader_didMoveToWindow, (IMP *)&orig_directInboxHeader_didMoveToWindow);
        MGHookInstanceMethodIfPresent(cls, @selector(setSeparatorAlpha:), (IMP)hook_directInboxHeader_setSeparatorAlpha, (IMP *)&orig_directInboxHeader_setSeparatorAlpha);

        MGApplyLiquidGlassExperimentOverridesIfEnabled();
    });
}

// MARK: - Progressive Blur Hooks
%group MGProgressiveBlurHooks
%hook UIScrollEdgeEffect
+ (void)hide {
    // No-op to prevent globally hiding scroll-edge effects
}

- (BOOL)ig_isHidden {
    return NO; // Always show the progressive blur
}

- (void)ig_setIsHidden:(BOOL)hidden {
    %orig(NO); // Intercept and prevent individual hiders
}
%end
%end

extern "C" void MGInstallProgressiveBlurHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (objc_getClass("UIScrollEdgeEffect")) {
            %init(MGProgressiveBlurHooks);
            MGLog(@"LiquidGlass", @"MGProgressiveBlurHooks successfully installed!");
        } else {
            MGLog(@"LiquidGlass", @"UIScrollEdgeEffect class not found at runtime, skipping hooks.");
        }
    });
}

#pragma clang diagnostic pop
