#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>

#include "../../../modules/MGSideloadFix/fishhook/fishhook.h"
#import "MGLiquidGlassGates.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"

typedef BOOL (*MG_BOOL_MSG)(id self, SEL _cmd);
typedef void (*MG_VOID_MSG)(id self, SEL _cmd);

static MGLiquidGlassMode MGLiquidGlassCurrentMode(void) {
    return [MGUtils mg_liquidGlassMode];
}

// MARK: - Gate registry
//
// Every value forced Liquid Glass writes or answers is a named gate. Dev builds
// can leave single gates to Instagram for the next launch and record, per gate,
// what Instagram would have answered next to what MartyGram answered, so a
// regression can be narrowed to one gate (Tools > Diagnostics > Liquid Glass
// Gates). Release builds keep the original behavior: every gate forced and
// Instagram's evaluation never run.

#if MG_DEV
#define MG_LG_DEV 1
#else
#define MG_LG_DEV 0
#endif

typedef NS_ENUM(NSInteger, MGLGGate) {
    MGLGGateGlobalFlagWrite = 0,
    MGLGGateToggleSetIsEnabled,
    MGLGGateNavOverrideIsEnabled,
    MGLGGateNavOverrideRenderingOptimization,
    MGLGGateNavOverrideLegibilityBlur,
    MGLGGateNavOverrideSegmentedTabsGlassDisabled,
    MGLGGateNavOverrideBrowserChromeGlassDisabled,
    MGLGGateNavOverrideOtherNavBarHeight,
    MGLGGateToggleIsEnabled,
    MGLGGateNavIsEnabled,
    MGLGGateNavIsHomeFeedHeaderEnabled,
    MGLGGateNavRenderingOptimization,
    MGLGGateNavLegibilityBlur,
    MGLGGateNavBrowserChromeGlass,
    MGLGGateNavSegmentedTabsGlassDisabled,
    MGLGGateNavOtherNavBarHeight,
    MGLGGateLauncherContentStylePinning,
    MGLGGateLauncherEaseInOutBlur,
    MGLGGateLauncherCGContextBlur,
    MGLGGateLauncherSystemDefaultGlass,
    MGLGGateGlassIsEnabled,
    MGLGGateVideoBackButton,
    MGLGGateVideoCameraEntryButton,
    MGLGGateAlertDialogGlass,
    MGLGGateAlertActionEnableGlass,
    MGLGGateFloatingTabBar,
    MGLGGateTabBarDynamicSizing,
    MGLGGateTabBarEnhancedDynamicSizing,
    MGLGGateTabBarViewPointFix,
    MGLGGateTabBarStyle,
    MGLGGateCount
};

// Stable identifiers: they name the pref that skips the gate, so never reorder
// their meaning. Group, then the symbol Instagram exposes.
static const char *const kMGLGGateNames[MGLGGateCount][2] = {
    {"Writes", "IGLiquidGlass.isEnabled (static)"},
    {"Writes", "SwizzleToggle setIsEnabled:"},
    {"Writes", "Nav overrideIsEnabled:"},
    {"Writes", "Nav overrideIsGlassRenderingOptimizationEnabled:"},
    {"Writes", "Nav overrideIsLegibilityBlurEnabled:"},
    {"Writes", "Nav overrideIsProfileSegmentedTabsGlassDisabled:"},
    {"Writes", "Nav overrideIsBrowserChromeGlassDisabled:"},
    {"Writes", "Nav overrideIsProfileOtherNavBarHeightMatchSelf:"},
    {"Navigation", "SwizzleToggle isEnabled"},
    {"Navigation", "Nav isEnabled"},
    {"Navigation", "Nav isHomeFeedHeaderEnabled"},
    {"Navigation", "Nav isGlassRenderingOptimizationEnabled"},
    {"Navigation", "Nav isLegibilityBlurEnabled"},
    {"Navigation", "Nav isBrowserChromeGlassEnabled"},
    {"Navigation", "Nav isProfileSegmentedTabsGlassDisabled"},
    {"Navigation", "Nav isProfileOtherNavBarHeightMatchSelf"},
    {"Launcher config", "isLiquidGlassNavigationContentStylePinningEnabled"},
    {"Launcher config", "isLiquidGlassEaseInOutBlurEnabled"},
    {"Launcher config", "isLiquidGlassCGContextBlurEnabled"},
    {"Launcher config", "isSystemDefaultGlassEnabled"},
    {"Components", "+IGLiquidGlass isEnabled"},
    {"Components", "IGUnifiedVideoBackButton _isLiquidGlassEnabled"},
    {"Components", "IGUnifiedVideoCameraEntryPointButton _isLiquidGlassEnabled"},
    {"Components", "+IGDSAlertDialogLiquidGlass isEnabled"},
    {"Components", "IGDSAlertDialogActionButton enableLiquidGlass"},
    {"Tab bar", "IGFloatingTabBarEnabled"},
    {"Tab bar", "IGTabBarDynamicSizingEnabled"},
    {"Tab bar", "IGTabBarEnhancedDynamicSizingEnabled"},
    {"Tab bar", "IGTabBarViewPointFixEnabled"},
    {"Tab bar", "IGTabBarStyleForLauncherSet"},
};

static BOOL sMGLGSkipped[MGLGGateCount];
static BOOL sMGLGInstalled[MGLGGateCount];
// -1 until the first read: what Instagram answered, and what the caller got.
static volatile NSInteger sMGLGInstagramValue[MGLGGateCount];
static volatile NSInteger sMGLGReturnedValue[MGLGGateCount];
static volatile uint64_t sMGLGReads[MGLGGateCount];
// Originals of the block-based getter hooks, by gate.
static IMP sMGLGOriginal[MGLGGateCount];

static NSString *MGLGGateSkipKey(NSInteger gate) {
    return [NSString stringWithFormat:@"tools_lg_gate_skip_%s", kMGLGGateNames[gate][1]];
}

// Skips are read once: the mode itself is per launch, and some gates are read
// on every frame.
static void MGLGLoadSkips(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        for (NSInteger gate = 0; gate < MGLGGateCount; gate++) {
            sMGLGInstagramValue[gate] = -1;
            sMGLGReturnedValue[gate] = -1;
            sMGLGSkipped[gate] = MG_LG_DEV && [MGUtils getBoolPref:MGLGGateSkipKey(gate)];
            if (sMGLGSkipped[gate])
                MGLog(@"LiquidGlass", @"Gate left to Instagram: %s", kMGLGGateNames[gate][1]);
        }
    });
}

static inline BOOL MGLGIsSkipped(MGLGGate gate) {
    if (!MG_LG_DEV)
        return NO;
    MGLGLoadSkips();
    return sMGLGSkipped[gate];
}

static inline void MGLGRecord(MGLGGate gate, NSInteger instagramValue, NSInteger returnedValue) {
    if (!MG_LG_DEV)
        return;
    if (instagramValue >= 0)
        sMGLGInstagramValue[gate] = instagramValue;
    sMGLGReturnedValue[gate] = returnedValue;
    sMGLGReads[gate]++;
}

// A gate hook body. Forced modes answer the gate themselves and Follow asks
// Instagram; release builds only run Instagram's evaluation in Follow. Dev builds
// also run it beside a forced answer to record it, and answer with it when the
// gate is left to Instagram.
#define MG_LIQUID_GLASS_GATE_ID(gate, origCall)                                         \
    ({                                                                                    \
        BOOL mg_value;                                                                   \
        MGLiquidGlassMode mg_gate_mode = MGLiquidGlassCurrentMode();                   \
        if (mg_gate_mode == MGLiquidGlassModeFollow || MGLGIsSkipped(gate)) {          \
            mg_value = (BOOL)(origCall);                                                 \
            MGLGRecord(gate, mg_value, mg_value);                                      \
        } else {                                                                          \
            mg_value = mg_gate_mode == MGLiquidGlassModeOn;                            \
            MGLGRecord(gate, MG_LG_DEV ? (NSInteger)(BOOL)(origCall) : -1, mg_value);  \
        }                                                                                 \
        mg_value;                                                                        \
    })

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

static Class MGLiquidGlassSwizzleToggleClass(void) {
    Class c = objc_getClass("_TtC20IGLiquidGlassSwizzle26IGLiquidGlassSwizzleToggle");
    if (!c)
        c = objc_getClass("IGLiquidGlassSwizzle.IGLiquidGlassSwizzleToggle");
    return c;
}

// Instagram's Swift code reads the IGLiquidGlass.isEnabled static directly, so
// hooking its @objc getter alone misses most reads. FBSharedFramework exports
// the static's addressor, which returns the flag's storage.
static void MGLiquidGlassWriteGlobalFlag(BOOL enabled) {
    typedef BOOL *(*MGLiquidGlassFlagAddressor)(void);
    MGLiquidGlassFlagAddressor addressor = (MGLiquidGlassFlagAddressor)dlsym(RTLD_DEFAULT, "$s13IGLiquidGlassAAC9isEnabledSbvau");
    BOOL *flag = addressor ? addressor() : NULL;
    if (!flag) {
        MGLog(@"LiquidGlass", @"IGLiquidGlass.isEnabled storage unavailable");
        return;
    }
    sMGLGInstalled[MGLGGateGlobalFlagWrite] = YES;
    if (MGLGIsSkipped(MGLGGateGlobalFlagWrite)) {
        MGLGRecord(MGLGGateGlobalFlagWrite, *flag, *flag);
        return;
    }
    MGLGRecord(MGLGGateGlobalFlagWrite, *flag, enabled);
    *flag = enabled;
}

// One forced write, unless the gate is left to Instagram.
static void MGLiquidGlassApplyOverride(MGLGGate gate, id target, SEL sel, BOOL value) {
    if (!target || ![target respondsToSelector:sel])
        return;
    sMGLGInstalled[gate] = YES;
    if (MGLGIsSkipped(gate))
        return;
    MGLiquidGlassCallOverrideBool(target, sel, value);
    MGLGRecord(gate, -1, value);
}

// Writes the forced state into every place Instagram keeps it: the global flag,
// the native button toggle, and each navigation experiment sub-gate. Left to the
// server, the sub-gates mix glass and classic chrome differently per launch.
// Builds without the navigation experiment (410) are left untouched; their glass
// machinery predates these gates.
extern "C" void MGApplyLiquidGlassExperimentOverridesIfEnabled(void) {
    MGLiquidGlassMode mode = MGLiquidGlassCurrentMode();
    if (mode == MGLiquidGlassModeFollow)
        return;
    id nav = MGLiquidGlassSharedSingleton(MGLiquidGlassNavHelperClass());
    if (!nav) {
        MGLog(@"LiquidGlass", @"NavExperimentHelper unavailable; override skipped");
        return;
    }
    BOOL on = mode == MGLiquidGlassModeOn;
    MGLiquidGlassWriteGlobalFlag(on);
    MGLiquidGlassApplyOverride(MGLGGateToggleSetIsEnabled, MGLiquidGlassSharedSingleton(MGLiquidGlassSwizzleToggleClass()), @selector(setIsEnabled:), on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideIsEnabled, nav, @selector(overrideIsEnabled:), on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideRenderingOptimization, nav, @selector(overrideIsGlassRenderingOptimizationEnabled:), on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideLegibilityBlur, nav, @selector(overrideIsLegibilityBlurEnabled:), on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideSegmentedTabsGlassDisabled, nav, @selector(overrideIsProfileSegmentedTabsGlassDisabled:), !on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideBrowserChromeGlassDisabled, nav, @selector(overrideIsBrowserChromeGlassDisabled:), !on);
    MGLiquidGlassApplyOverride(MGLGGateNavOverrideOtherNavBarHeight, nav, @selector(overrideIsProfileOtherNavBarHeightMatchSelf:), on);
    MGLog(@"LiquidGlass", @"Applied forced Liquid Glass state on=%d", on);
}

// Forces a BOOL getter to a fixed value for the whole launch. Only installed in
// forced modes, which never change without a restart.
static void MGLiquidGlassForceBoolGetter(MGLGGate gate, Class cls, SEL selector, BOOL value) {
    if (!cls || !class_getInstanceMethod(cls, selector))
        return;
    IMP replacement = imp_implementationWithBlock(^BOOL(id receiver) {
        IMP original = sMGLGOriginal[gate];
        if (MGLGIsSkipped(gate)) {
            BOOL instagramValue = original ? ((BOOL (*)(id, SEL))original)(receiver, selector) : NO;
            MGLGRecord(gate, instagramValue, instagramValue);
            return instagramValue;
        }
        if (MG_LG_DEV)
            MGLGRecord(gate, original ? ((BOOL (*)(id, SEL))original)(receiver, selector) : -1, value);
        return value;
    });
    MSHookMessageEx(cls, selector, replacement, &sMGLGOriginal[gate]);
    sMGLGInstalled[gate] = YES;
}

static MG_VOID_MSG orig_alertActionButton_enableLiquidGlass;
static void hook_alertActionButton_enableLiquidGlass(id self, SEL _cmd) {
    BOOL skipped = MGLGIsSkipped(MGLGGateAlertActionEnableGlass);
    BOOL blocked = !skipped && MGLiquidGlassCurrentMode() == MGLiquidGlassModeOff;
    MGLGRecord(MGLGGateAlertActionEnableGlass, 1, !blocked);
    if (blocked)
        return;
    if (orig_alertActionButton_enableLiquidGlass)
        orig_alertActionButton_enableLiquidGlass(self, _cmd);
}

// The getters Instagram still reads through the ObjC runtime, pinned to the
// same state the writes above store.
static void MGInstallLiquidGlassForcedGetterHooks(BOOL on) {
    Class nav = MGLiquidGlassNavHelperClass();
    MGLiquidGlassForceBoolGetter(MGLGGateNavRenderingOptimization, nav, @selector(isGlassRenderingOptimizationEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateNavLegibilityBlur, nav, @selector(isLegibilityBlurEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateNavBrowserChromeGlass, nav, @selector(isBrowserChromeGlassEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateNavSegmentedTabsGlassDisabled, nav, @selector(isProfileSegmentedTabsGlassDisabled), !on);
    MGLiquidGlassForceBoolGetter(MGLGGateNavOtherNavBarHeight, nav, @selector(isProfileOtherNavBarHeightMatchSelf), on);

    // Rendering and styling gates of the shared component config. Their exact
    // effect is still being verified on device.
    Class launcher = objc_getClass("IGDSLauncherConfig");
    MGLiquidGlassForceBoolGetter(MGLGGateLauncherContentStylePinning, launcher, @selector(isLiquidGlassNavigationContentStylePinningEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateLauncherEaseInOutBlur, launcher, @selector(isLiquidGlassEaseInOutBlurEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateLauncherCGContextBlur, launcher, @selector(isLiquidGlassCGContextBlurEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateLauncherSystemDefaultGlass, launcher, @selector(isSystemDefaultGlassEnabled), on);

    Class glass = objc_getClass("_TtC13IGLiquidGlass13IGLiquidGlass");
    MGLiquidGlassForceBoolGetter(MGLGGateGlassIsEnabled, glass ? object_getClass(glass) : Nil, @selector(isEnabled), on);

    MGLiquidGlassForceBoolGetter(MGLGGateVideoBackButton, objc_getClass("IGUnifiedVideoBackButton"), @selector(_isLiquidGlassEnabled), on);
    MGLiquidGlassForceBoolGetter(MGLGGateVideoCameraEntryButton, objc_getClass("IGUnifiedVideoCameraEntryPointButton"), @selector(_isLiquidGlassEnabled), on);

    // The alert dialog's own gate: it picks the glass background and whether
    // each action button gets enableLiquidGlass (a clear background over the
    // glass), so leaving it to the server mixes glass and opaque parts.
    Class alertGlass = objc_getClass("_TtC26IGDSAlertDialogLiquidGlass26IGDSAlertDialogLiquidGlass");
    MGLiquidGlassForceBoolGetter(MGLGGateAlertDialogGlass, alertGlass ? object_getClass(alertGlass) : Nil, @selector(isEnabled), on);

    Class alertAction = objc_getClass("IGDSAlertDialogActionButton");
    if (alertAction && class_getInstanceMethod(alertAction, @selector(enableLiquidGlass)))
    {
        MSHookMessageEx(alertAction, @selector(enableLiquidGlass), (IMP)hook_alertActionButton_enableLiquidGlass, (IMP *)&orig_alertActionButton_enableLiquidGlass);
        sMGLGInstalled[MGLGGateAlertActionEnableGlass] = YES;
    }
}

// MARK: - UIScrollEdgeEffect declaration
// iOS 26+ SDKs declare the class publicly; older ones need the full declaration.
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 260000
#define MG_SCROLL_EDGE_EFFECT_DECL UIScrollEdgeEffect (MGPrivate)
#else
#define MG_SCROLL_EDGE_EFFECT_DECL UIScrollEdgeEffect : NSObject
#endif
@interface MG_SCROLL_EDGE_EFFECT_DECL
+ (void)hide;
- (BOOL)ig_isHidden;
- (void)ig_setIsHidden:(BOOL)hidden;
@end

// MARK: - Native button experiment

static MG_BOOL_MSG orig_swizzleToggle_isEnabled;
static BOOL hook_swizzleToggle_isEnabled(id self, SEL _cmd) {
    return MG_LIQUID_GLASS_GATE_ID(MGLGGateToggleIsEnabled, orig_swizzleToggle_isEnabled ? orig_swizzleToggle_isEnabled(self, _cmd) : NO);
}

static MG_BOOL_MSG orig_navigationExperiment_isEnabled;
static BOOL hook_navigationExperiment_isEnabled(id self, SEL _cmd) {
    return MG_LIQUID_GLASS_GATE_ID(MGLGGateNavIsEnabled, orig_navigationExperiment_isEnabled ? orig_navigationExperiment_isEnabled(self, _cmd) : NO);
}

static MG_BOOL_MSG orig_navigationExperiment_isHomeFeedHeaderEnabled;
static BOOL hook_navigationExperiment_isHomeFeedHeaderEnabled(id self, SEL _cmd) {
    return MG_LIQUID_GLASS_GATE_ID(MGLGGateNavIsHomeFeedHeaderEnabled, orig_navigationExperiment_isHomeFeedHeaderEnabled ? orig_navigationExperiment_isHomeFeedHeaderEnabled(self, _cmd) : NO);
}

// MARK: - Native surface feature symbols

// These take the launcher config (mobileConfig on newer builds) as their first
// argument and retain it, so the hooks forward it untouched and MartyGram never
// calls them itself: an invented argument crashes inside Instagram.
static BOOL (*orig_IGFloatingTabBarEnabled)(void *config);
static BOOL (*orig_IGTabBarDynamicSizingEnabled)(void *config);
static BOOL (*orig_IGTabBarEnhancedDynamicSizingEnabled)(void *config);
static BOOL (*orig_IGTabBarViewPointFixEnabled)(void *config);
static NSInteger (*orig_IGTabBarStyleForLauncherSet)(void *config);

#define MG_LIQUID_GLASS_BOOL_FISHHOOK(name, gate)                                        \
    static BOOL hook_##name(void *config) {                                               \
        return MG_LIQUID_GLASS_GATE_ID(gate, orig_##name ? orig_##name(config) : NO);    \
    }

MG_LIQUID_GLASS_BOOL_FISHHOOK(IGFloatingTabBarEnabled, MGLGGateFloatingTabBar)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarDynamicSizingEnabled, MGLGGateTabBarDynamicSizing)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarEnhancedDynamicSizingEnabled, MGLGGateTabBarEnhancedDynamicSizing)
MG_LIQUID_GLASS_BOOL_FISHHOOK(IGTabBarViewPointFixEnabled, MGLGGateTabBarViewPointFix)

// The last tab bar style Instagram chose on its own, recorded in Follow mode.
static volatile NSInteger sMGObservedTabBarStyle = 0;

// 0 is the classic tab bar, the value Instagram returns while the floating tab
// bar gate is off; 1 is the floating style.
static NSInteger hook_IGTabBarStyleForLauncherSet(void *config) {
    MGLiquidGlassMode mode = MGLiquidGlassCurrentMode();
    if (mode != MGLiquidGlassModeFollow && !MGLGIsSkipped(MGLGGateTabBarStyle)) {
        NSInteger forced = mode == MGLiquidGlassModeOn ? 1 : 0;
        MGLGRecord(MGLGGateTabBarStyle, MG_LG_DEV && orig_IGTabBarStyleForLauncherSet ? orig_IGTabBarStyleForLauncherSet(config) : -1, forced);
        return forced;
    }
    NSInteger style = orig_IGTabBarStyleForLauncherSet ? orig_IGTabBarStyleForLauncherSet(config) : 0;
    sMGObservedTabBarStyle = style;
    MGLGRecord(MGLGGateTabBarStyle, style, style);
    return style;
}

// Whether Instagram itself turns Liquid Glass on for this account: the
// navigation experiment where it exists (iOS 26+ on newer builds), otherwise the
// tab bar style Instagram picked this launch. Only meaningful in Follow mode,
// where nothing overrides either gate.
extern "C" BOOL MGLiquidGlassInstagramEnabled(void) {
    if (SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"26.0")) {
        id nav = MGLiquidGlassSharedSingleton(MGLiquidGlassNavHelperClass());
        if (nav && [nav respondsToSelector:@selector(isEnabled)]) {
            if (orig_navigationExperiment_isEnabled)
                return orig_navigationExperiment_isEnabled(nav, @selector(isEnabled));
            return ((BOOL (*)(id, SEL))objc_msgSend)(nav, @selector(isEnabled));
        }
    }
    return sMGObservedTabBarStyle != 0;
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
// The behavior applies to the floating tab bar however it got turned on.
static MGLiquidGlassTabBarMode MGEffectiveLiquidGlassTabBarMode(void) {
    if (MGLiquidGlassCurrentMode() == MGLiquidGlassModeOff)
        return MGLiquidGlassTabBarModeDefault;
    return MGCurrentLiquidGlassTabBarMode();
}

static void hook_tabBar_setScaleProgress(id self, SEL _cmd, double progress) {
    MGLiquidGlassTabBarMode mode = MGEffectiveLiquidGlassTabBarMode();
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
    MGLiquidGlassTabBarMode mode = MGEffectiveLiquidGlassTabBarMode();
    if (mode != MGLiquidGlassTabBarModeDefault)
        return;
    if (orig_tabBar_scaleDownWithInteraction)
        orig_tabBar_scaleDownWithInteraction(self, _cmd, interaction);
}

static void MGHookInstanceMethodIfPresent(Class cls, SEL selector, IMP replacement, IMP *original) {
    if (cls && class_getInstanceMethod(cls, selector)) {
        MSHookMessageEx(cls, selector, replacement, original);
    }
}

extern "C" void MGInstallLiquidGlassHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGLiquidGlassMode mode = MGLiquidGlassCurrentMode();

        // Tab Bar Behavior applies to the floating tab bar in every mode but
        // Off, including when Instagram's own rollout turned it on.
        Class tabBarClass = objc_getClass("IGLiquidGlassInteractiveTabBar");
        MGHookInstanceMethodIfPresent(tabBarClass, @selector(setScaleProgress:), (IMP)hook_tabBar_setScaleProgress, (IMP *)&orig_tabBar_setScaleProgress);
        MGHookInstanceMethodIfPresent(tabBarClass, @selector(scaleDownWithInteraction:), (IMP)hook_tabBar_scaleDownWithInteraction,
                                       (IMP *)&orig_tabBar_scaleDownWithInteraction);

        // Follow leaves every gate to Instagram. The tab bar style hook still
        // installs as a pure pass-through that records Instagram's choice, for
        // the settings switch on builds without the navigation experiment.
        if (mode == MGLiquidGlassModeFollow) {
            int observed = rebind_symbols((struct rebinding[]){
                                              {"IGTabBarStyleForLauncherSet", (void *)hook_IGTabBarStyleForLauncherSet, (void **)&orig_IGTabBarStyleForLauncherSet},
                                          },
                                          1);
            MGLog(@"LiquidGlass", @"Following Instagram; gate hooks skipped, style observer result=%d", observed);
            return;
        }

        // The tab bar reshape (floating pill) is shape-only and works on any
        // iOS: the tab bar experiment gates just change the bar's layout, not
        // its material. These install whenever the mode is forced.
        // IGTabBarHomecomingWithFloatingTabEnabled is deliberately left to
        // Instagram: forcing it drops the Reels bottom legibility blur on the
        // first reels after launch.
        int result = rebind_symbols((struct rebinding[]){
                                        {"IGFloatingTabBarEnabled", (void *)hook_IGFloatingTabBarEnabled, (void **)&orig_IGFloatingTabBarEnabled},
                                        {"IGTabBarDynamicSizingEnabled", (void *)hook_IGTabBarDynamicSizingEnabled, (void **)&orig_IGTabBarDynamicSizingEnabled},
                                        {"IGTabBarEnhancedDynamicSizingEnabled", (void *)hook_IGTabBarEnhancedDynamicSizingEnabled, (void **)&orig_IGTabBarEnhancedDynamicSizingEnabled},
                                        {"IGTabBarViewPointFixEnabled", (void *)hook_IGTabBarViewPointFixEnabled, (void **)&orig_IGTabBarViewPointFixEnabled},
                                        {"IGTabBarStyleForLauncherSet", (void *)hook_IGTabBarStyleForLauncherSet, (void **)&orig_IGTabBarStyleForLauncherSet},
                                    },
                                    5);
        MGLog(@"LiquidGlass", @"Surface fishhook result=%d mode=%ld", result, (long)mode);
        for (NSInteger gate = MGLGGateFloatingTabBar; gate <= MGLGGateTabBarStyle; gate++)
            sMGLGInstalled[gate] = result == 0;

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

        Class cls = MGLiquidGlassSwizzleToggleClass();
        MGHookInstanceMethodIfPresent(cls, @selector(isEnabled), (IMP)hook_swizzleToggle_isEnabled, (IMP *)&orig_swizzleToggle_isEnabled);
        sMGLGInstalled[MGLGGateToggleIsEnabled] = orig_swizzleToggle_isEnabled != NULL;

        cls = objc_getClass("IGLiquidGlassExperimentHelper.IGLiquidGlassNavigationExperimentHelper");
        MGHookInstanceMethodIfPresent(cls, @selector(isEnabled), (IMP)hook_navigationExperiment_isEnabled, (IMP *)&orig_navigationExperiment_isEnabled);
        MGHookInstanceMethodIfPresent(cls, @selector(isHomeFeedHeaderEnabled), (IMP)hook_navigationExperiment_isHomeFeedHeaderEnabled,
                                           (IMP *)&orig_navigationExperiment_isHomeFeedHeaderEnabled);
        sMGLGInstalled[MGLGGateNavIsEnabled] = orig_navigationExperiment_isEnabled != NULL;
        sMGLGInstalled[MGLGGateNavIsHomeFeedHeaderEnabled] = orig_navigationExperiment_isHomeFeedHeaderEnabled != NULL;

        // 410 has none of these classes, and its glass predates the gates.
        if (MGLiquidGlassNavHelperClass())
            MGInstallLiquidGlassForcedGetterHooks(mode == MGLiquidGlassModeOn);

        // Once now, before Instagram builds its first screens, and again after
        // launch settles: Instagram can rewrite the global flag and the toggle
        // while it sets up the session.
        MGApplyLiquidGlassExperimentOverridesIfEnabled();
        dispatch_async(dispatch_get_main_queue(), ^{
            MGApplyLiquidGlassExperimentOverridesIfEnabled();
        });
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *notification) {
                                                          MGApplyLiquidGlassExperimentOverridesIfEnabled();
                                                      }];
    });
}

// MARK: - Scroll edge style hooks
//
// interface_scroll_edge_style drives the top edge effect of every scroll view:
// off lets Instagram disable it as usual, default keeps it visible with the system style,
// and soft and hard pin that style. Bottom and side edges always keep the
// system treatment: a style forced onto the edge behind a
// toolbar or tab bar renders a flat band on iOS 27 instead of the blur.
//
// Only scroll views whose content runs under a top bar get the effect. Every
// other scroll view keeps its top edge hidden: full-screen containers, story
// viewers, carousels and small inner lists have nothing to separate from, and
// on the iOS 27 SDK such a container draws its edge over all of its content,
// which blurs the navigation chrome and story header inside it.
//
// The hooks stay installed on iOS 26+ and read the mode at call time, so every
// mode except Off applies live. Instagram hides edge effects once while it sets
// screens up, so returning to Off needs a restart to bring those hides back.

typedef NS_ENUM(NSInteger, MGScrollEdgeMode) {
    MGScrollEdgeModeOff = 0,
    MGScrollEdgeModeDefault,
    MGScrollEdgeModeSoft,
    MGScrollEdgeModeHard,
};

static MGScrollEdgeMode sMGScrollEdgeMode = MGScrollEdgeModeOff;
// Set while a live sweep runs; collects every scroll view whose edge effect
// changed.
static NSHashTable<UIScrollView *> *sMGScrollEdgeChangedScrollViews;

// Stamped on the effect fetched through -topEdgeEffect. The effect object has
// no public edge identity, and the setter hooks must leave other edges alone.
// Holds whether the owning scroll view is eligible for a forced style.
static char kMGScrollEdgeTopKey;
// Stamped when MartyGram hid the effect, so only those hides are ever undone.
static char kMGScrollEdgeMartyGramHiddenKey;
// Stamped when MartyGram replaced the style, so default can restore automatic.
static char kMGScrollEdgeForcedStyleKey;

static MGScrollEdgeMode MGScrollEdgeModeForPreference(NSString *preference) {
    if ([preference isEqualToString:@"off"])
        return MGScrollEdgeModeOff;
    if ([preference isEqualToString:@"soft"])
        return MGScrollEdgeModeSoft;
    if ([preference isEqualToString:@"hard"])
        return MGScrollEdgeModeHard;
    return MGScrollEdgeModeDefault;
}

static id MGScrollEdgeStyleObject(SEL selector) {
    Class styleClass = objc_getClass("UIScrollEdgeEffectStyle");
    if (![styleClass respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(styleClass, selector);
}

// The style MartyGram pins on top edges, or nil to follow the system.
static id MGScrollEdgeForcedStyle(void) {
    switch (sMGScrollEdgeMode) {
    case MGScrollEdgeModeSoft:
        return MGScrollEdgeStyleObject(@selector(softStyle));
    case MGScrollEdgeModeHard:
        return MGScrollEdgeStyleObject(@selector(hardStyle));
    default:
        return nil;
    }
}

// A top bar or header shows up as a real top inset. Containers report none,
// and inner lists only a few points of padding.
static BOOL MGScrollEdgeIsEligible(UIScrollView *scrollView) {
    return scrollView.adjustedContentInset.top >= 20.0;
}

static id MGTopEdgeEffect(UIScrollView *scrollView) {
    if (![scrollView respondsToSelector:@selector(topEdgeEffect)])
        return nil;
    id effect = ((id (*)(id, SEL))objc_msgSend)(scrollView, @selector(topEdgeEffect));
    if (effect) {
        NSNumber *eligible = @(MGScrollEdgeIsEligible(scrollView));
        if (![objc_getAssociatedObject(effect, &kMGScrollEdgeTopKey) isEqual:eligible])
            objc_setAssociatedObject(effect, &kMGScrollEdgeTopKey, eligible, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return effect;
}

static BOOL MGTopEdgeEffectIsEligible(id effect) {
    return [objc_getAssociatedObject(effect, &kMGScrollEdgeTopKey) boolValue];
}

// Hides the top edge of ineligible scroll views, and in Hard mode while the
// content rests at the top: an explicitly set hard style stays visible once
// shown, unlike the system-resolved one, which fades out at rest.
static BOOL MGUpdateTopEdgeVisibility(UIScrollView *scrollView, id effect) {
    if (!effect || ![effect respondsToSelector:@selector(setHidden:)] || ![effect respondsToSelector:@selector(isHidden)])
        return NO;
    BOOL wantsHidden = NO;
    if (sMGScrollEdgeMode != MGScrollEdgeModeOff && !MGTopEdgeEffectIsEligible(effect)) {
        wantsHidden = YES;
    } else if (sMGScrollEdgeMode == MGScrollEdgeModeHard && scrollView.window) {
        // Half a point of slack absorbs fractional insets and rubber-band settling.
        wantsHidden = scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 0.5;
    }
    BOOL isHidden = ((BOOL (*)(id, SEL))objc_msgSend)(effect, @selector(isHidden));
    if (wantsHidden) {
        if (!isHidden) {
            objc_setAssociatedObject(effect, &kMGScrollEdgeMartyGramHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setHidden:), YES);
            return YES;
        }
    } else if (objc_getAssociatedObject(effect, &kMGScrollEdgeMartyGramHiddenKey)) {
        objc_setAssociatedObject(effect, &kMGScrollEdgeMartyGramHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (isHidden) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setHidden:), NO);
            return YES;
        }
    }
    return NO;
}

// Returns whether the edge effect's style or visibility actually changed, so
// live sweeps can leave untouched scroll views alone.
static BOOL MGApplyScrollEdgeMode(UIScrollView *scrollView) {
    id effect = MGTopEdgeEffect(scrollView);
    if (!effect || ![effect respondsToSelector:@selector(setStyle:)] || ![effect respondsToSelector:@selector(style)])
        return NO;

    BOOL changed = NO;
    id forced = MGTopEdgeEffectIsEligible(effect) ? MGScrollEdgeForcedStyle() : nil;
    id current = ((id (*)(id, SEL))objc_msgSend)(effect, @selector(style));
    if (forced) {
        objc_setAssociatedObject(effect, &kMGScrollEdgeForcedStyleKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (current != forced) {
            ((void (*)(id, SEL, id))objc_msgSend)(effect, @selector(setStyle:), forced);
            changed = YES;
        }
    } else if (objc_getAssociatedObject(effect, &kMGScrollEdgeForcedStyleKey)) {
        objc_setAssociatedObject(effect, &kMGScrollEdgeForcedStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id automatic = MGScrollEdgeStyleObject(@selector(automaticStyle));
        if (automatic && current != automatic) {
            ((void (*)(id, SEL, id))objc_msgSend)(effect, @selector(setStyle:), automatic);
            changed = YES;
        }
    }

    if (MGUpdateTopEdgeVisibility(scrollView, effect))
        changed = YES;
    if (changed)
        [sMGScrollEdgeChangedScrollViews addObject:scrollView];
    return changed;
}

static void MGForEachScrollView(UIView *root, void (^block)(UIScrollView *scrollView)) {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:UIScrollView.class])
            block((UIScrollView *)view);
        [stack addObjectsFromArray:view.subviews];
    }
}

// UIKit does not rebuild an edge effect's layers after a live style or
// visibility change until the scroll view and the effect view lay out again.
static void MGNudgeScrollEdgeLayout(UIScrollView *scrollView) {
    [scrollView setNeedsLayout];
    for (UIView *container in scrollView.subviews) {
        for (UIView *subview in container.subviews) {
            if ([NSStringFromClass(subview.class) containsString:@"ScrollEdgeEffect"]) {
                [container setNeedsLayout];
                [subview setNeedsLayout];
            }
        }
    }
}

// Rebuilding an edge effect can change a scroll view's top inset, which moves
// an open list. Keep each list's distance from its top edge rather than its raw
// offset: the raw offset fights UIKit whenever the inset really changed.
static void MGKeepScrollDistances(NSMapTable<UIScrollView *, NSNumber *> *distances) {
    for (UIScrollView *scrollView in distances) {
        if (scrollView.isTracking || scrollView.isDecelerating)
            continue;
        CGFloat distance = [[distances objectForKey:scrollView] doubleValue];
        CGPoint offset = scrollView.contentOffset;
        offset.y = distance - scrollView.adjustedContentInset.top;
        if (fabs(offset.y - scrollView.contentOffset.y) > 0.5)
            [scrollView setContentOffset:offset animated:NO];
    }
}

static void MGReapplyScrollEdgeModeEverywhere(void) {
    NSString *preference = [MGUtils getStringPref:kMGPrefInterfaceScrollEdgeStyle];
    sMGScrollEdgeMode = MGScrollEdgeModeForPreference(preference);
    sMGScrollEdgeChangedScrollViews = [NSHashTable weakObjectsHashTable];
    NSMapTable<UIScrollView *, NSNumber *> *distances = [NSMapTable weakToStrongObjectsMapTable];

    // Everything, including the layout that rebuilds the effects and the
    // offset correction, commits in one transaction, so no frame ever shows
    // the list moved.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [UIView performWithoutAnimation:^{
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            MGForEachScrollView(window, ^(UIScrollView *scrollView) {
                [distances setObject:@(scrollView.contentOffset.y + scrollView.adjustedContentInset.top) forKey:scrollView];
            });
        }
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            MGForEachScrollView(window, ^(UIScrollView *scrollView) {
                MGApplyScrollEdgeMode(scrollView);
            });
        }
        NSHashTable<UIScrollView *> *changed = sMGScrollEdgeChangedScrollViews;
        sMGScrollEdgeChangedScrollViews = nil;
        for (UIScrollView *scrollView in changed) {
            MGNudgeScrollEdgeLayout(scrollView);
            [scrollView layoutIfNeeded];
        }
        // Only the lists that were touched get corrected.
        for (UIScrollView *scrollView in distances.keyEnumerator.allObjects) {
            if (![changed containsObject:scrollView])
                [distances removeObjectForKey:scrollView];
        }
        MGKeepScrollDistances(distances);
    }];
    [CATransaction commit];

    // Insets that settle on the following pass get the same correction.
    if (distances.count > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIView performWithoutAnimation:^{
                MGKeepScrollDistances(distances);
            }];
        });
    }
    MGLog(@"LiquidGlass", @"Scroll edge style applied live, style=%@, rebuilt=%lu", preference, (unsigned long)distances.count);
}

%group MGScrollEdgeHooks
%hook UIScrollEdgeEffect
+ (void)hide {
    // Instagram hides edge effects globally; every mode but Off keeps them.
    if (sMGScrollEdgeMode == MGScrollEdgeModeOff)
        %orig;
}

- (BOOL)ig_isHidden {
    return sMGScrollEdgeMode == MGScrollEdgeModeOff ? %orig : NO;
}

- (void)ig_setIsHidden:(BOOL)hidden {
    %orig(sMGScrollEdgeMode == MGScrollEdgeModeOff ? hidden : NO);
}

// UIKit writes the automatic style again while navigation chrome changes, and
// it resolves to hard on iOS 27, so pin top edges on every write.
- (void)setStyle:(id)style {
    id forced = MGTopEdgeEffectIsEligible(self) ? MGScrollEdgeForcedStyle() : nil;
    %orig(forced ?: style);
}
%end

// Edge effects are created lazily with the automatic style, so apply the mode
// as each scroll view lands in a window. UIScrollView has no public
// didMoveToWindow of its own, and the table and collection view overrides
// bypass one added here, so hook the private window move every subclass uses.
%hook UIScrollView
- (void)_didMoveFromWindow:(UIWindow *)fromWindow toWindow:(UIWindow *)toWindow {
    %orig;
    if (toWindow && sMGScrollEdgeMode != MGScrollEdgeModeOff)
        MGApplyScrollEdgeMode(self);
}

- (void)setContentOffset:(CGPoint)contentOffset {
    %orig;
    if (sMGScrollEdgeMode == MGScrollEdgeModeHard)
        MGUpdateTopEdgeVisibility(self, MGTopEdgeEffect(self));
}

- (void)setContentSize:(CGSize)contentSize {
    %orig;
    if (sMGScrollEdgeMode == MGScrollEdgeModeHard)
        MGUpdateTopEdgeVisibility(self, MGTopEdgeEffect(self));
}

- (void)adjustedContentInsetDidChange {
    %orig;
    // Eligibility follows the top inset, which settles after the first layout.
    if (sMGScrollEdgeMode != MGScrollEdgeModeOff && self.window)
        MGApplyScrollEdgeMode(self);
}
%end

%end

extern "C" void MGInstallProgressiveBlurHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (!objc_getClass("UIScrollEdgeEffect")) {
            MGLog(@"LiquidGlass", @"UIScrollEdgeEffect class not found at runtime, skipping hooks.");
            return;
        }
        NSString *preference = [MGUtils getStringPref:kMGPrefInterfaceScrollEdgeStyle];
        sMGScrollEdgeMode = MGScrollEdgeModeForPreference(preference);
        %init(MGScrollEdgeHooks);
        [[NSNotificationCenter defaultCenter] addObserverForName:MGScrollEdgeStyleDidChangeNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *notification) {
                                                          MGReapplyScrollEdgeModeEverywhere();
                                                      }];
        MGLog(@"LiquidGlass", @"Scroll edge hooks installed, style=%@", preference);
    });
}

#if MG_DEV
// MARK: - Gate diagnostics (dev)

static NSString *MGLGValueText(NSInteger value) {
    return value < 0 ? @"-" : [NSString stringWithFormat:@"%ld", (long)value];
}

NSArray<NSDictionary *> *MGLiquidGlassGateSnapshot(void) {
    MGLGLoadSkips();
    NSMutableArray<NSDictionary *> *gates = [NSMutableArray arrayWithCapacity:MGLGGateCount];
    for (NSInteger gate = 0; gate < MGLGGateCount; gate++) {
        [gates addObject:@{
            MGLiquidGlassGateGroupKey : @(kMGLGGateNames[gate][0]),
            MGLiquidGlassGateNameKey : @(kMGLGGateNames[gate][1]),
            MGLiquidGlassGateInstalledKey : @(sMGLGInstalled[gate]),
            MGLiquidGlassGateSkippedThisLaunchKey : @(sMGLGSkipped[gate]),
            MGLiquidGlassGateSkippedNextLaunchKey : @([MGUtils getBoolPref:MGLGGateSkipKey(gate)]),
            MGLiquidGlassGateInstagramValueKey : @(sMGLGInstagramValue[gate]),
            MGLiquidGlassGateReturnedValueKey : @(sMGLGReturnedValue[gate]),
            MGLiquidGlassGateReadsKey : @(sMGLGReads[gate]),
        }];
    }
    return gates;
}

void MGLiquidGlassGateSetSkippedNextLaunch(NSString *name, BOOL skipped) {
    for (NSInteger gate = 0; gate < MGLGGateCount; gate++) {
        if ([name isEqualToString:@(kMGLGGateNames[gate][1])]) {
            MGPreferenceSetObject(@(skipped), MGLGGateSkipKey(gate));
            return;
        }
    }
}

void MGLiquidGlassGateSetAllSkippedNextLaunch(BOOL skipped) {
    for (NSInteger gate = 0; gate < MGLGGateCount; gate++)
        MGPreferenceSetObject(@(skipped), MGLGGateSkipKey(gate));
}

// Plain English on purpose: this is a log for the maintainer, not UI.
NSString *MGLiquidGlassGateReport(void) {
    static NSString *const modes[] = {@"Default (Instagram decides)", @"forced On", @"forced Off"};
    MGLiquidGlassMode mode = MGLiquidGlassCurrentMode();
    NSMutableString *report = [NSMutableString stringWithFormat:@"MartyGram Liquid Glass gates\nLiquid Glass: %@\niOS %@\n",
                                                                modes[MAX(0, MIN(2, (NSInteger)mode))], UIDevice.currentDevice.systemVersion];
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    NSMutableString *all = [NSMutableString string];
    NSString *group = nil;
    for (NSDictionary *gate in MGLiquidGlassGateSnapshot()) {
        if (![gate[MGLiquidGlassGateGroupKey] isEqualToString:group]) {
            group = gate[MGLiquidGlassGateGroupKey];
            [all appendFormat:@"\n[%@]\n", group];
        }
        NSString *name = gate[MGLiquidGlassGateNameKey];
        NSInteger instagramValue = [gate[MGLiquidGlassGateInstagramValueKey] integerValue];
        NSInteger returnedValue = [gate[MGLiquidGlassGateReturnedValueKey] integerValue];
        NSString *line;
        if (![gate[MGLiquidGlassGateInstalledKey] boolValue])
            line = @"not hooked";
        else if (returnedValue < 0)
            line = @"not read yet";
        else if ([gate[MGLiquidGlassGateSkippedThisLaunchKey] boolValue])
            line = [NSString stringWithFormat:@"left to Instagram: %@", MGLGValueText(returnedValue)];
        else if (instagramValue < 0)
            line = [NSString stringWithFormat:@"MartyGram sets %@", MGLGValueText(returnedValue)];
        else if (instagramValue != returnedValue)
            line = [NSString stringWithFormat:@"CHANGED Instagram %@ -> MartyGram %@", MGLGValueText(instagramValue), MGLGValueText(returnedValue)];
        else
            line = [NSString stringWithFormat:@"same as Instagram: %@", MGLGValueText(returnedValue)];
        if ([gate[MGLiquidGlassGateSkippedNextLaunchKey] boolValue] != [gate[MGLiquidGlassGateSkippedThisLaunchKey] boolValue])
            line = [line stringByAppendingString:@" (changes after relaunch)"];
        [all appendFormat:@"  %@: %@, %@ reads\n", name, line, gate[MGLiquidGlassGateReadsKey]];
        if ([line hasPrefix:@"CHANGED"])
            [changed addObject:[NSString stringWithFormat:@"  %@: Instagram %@ -> MartyGram %@", name, MGLGValueText(instagramValue), MGLGValueText(returnedValue)]];
    }
    [report appendFormat:@"\nChanged by MartyGram (%lu):\n%@\n", (unsigned long)changed.count,
                         changed.count ? [changed componentsJoinedByString:@"\n"] : @"  (none)"];
    [report appendFormat:@"\nAll gates (1 = on, 0 = off):%@", all];
    return report;
}
#endif

#pragma clang diagnostic pop
