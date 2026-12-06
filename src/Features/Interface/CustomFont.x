#import "../../App/MGStabilityGuard.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Fonts/MGFontManager.h"
#import "../../Utils.h"

// Replaces the app-wide typeface with a font the user imported.
//
// Two families of entry point matter. Instagram's own text goes through the
// `ig_*SystemFont*` category on UIFont (its design system funnels every label
// through those), and UIKit's own chrome -- alerts, the keyboard, MartyGram's own
// settings UI -- goes through `+systemFontOfSize:` and friends. Hooking only the
// first leaves half the app untouched, which reads as a broken feature.
//
// Everything here replaces the *face* and never the size: each hook calls through
// first and rebuilds at the size the original returned. That keeps Dynamic Type
// working (the `*DynamicFont*` variants scale the size before returning it) and
// means a font that IG sized specially stays sized specially.
//
// Deliberately NOT hooked:
//   - monospaced-digit variants: swapping in a proportional face breaks the
//     column alignment they exist for (timers, view counts, countdowns).
//   - branded and script faces (`ig_LogoRegularOfSize:`, `ig_Sans*`, and the
//     story text-tool fonts): those are artwork and composer content, not UI
//     chrome. Replacing them would corrupt the logo and the story font picker.

static inline UIFont *MGCustomFontReplace(UIFont *original, UIFontWeight weight, BOOL italic) {
    if (!original)
        return original;
    UIFont *replacement = [MGFontManager fontOfSize:original.pointSize weight:weight italic:italic];
    return replacement ?: original;
}

// The weight a UIKit font already carries, so the replacement can match a font
// UIKit derived rather than one we were told the weight of.
static UIFontWeight MGCustomFontWeightOf(UIFont *font) {
    NSDictionary *traits = [font.fontDescriptor objectForKey:UIFontDescriptorTraitsAttribute];
    NSNumber *weight = traits[UIFontWeightTrait];
    return weight ? weight.doubleValue : UIFontWeightRegular;
}

static BOOL MGCustomFontIsItalic(UIFont *font) {
    return (font.fontDescriptor.symbolicTraits & UIFontDescriptorTraitItalic) != 0;
}

%group MGCustomFontHooks

%hook UIFont

#pragma mark - UIKit chrome

+ (UIFont *)systemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightRegular, NO);
}

+ (UIFont *)systemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight {
    return MGCustomFontReplace(%orig, weight, NO);
}

+ (UIFont *)boldSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightBold, NO);
}

+ (UIFont *)italicSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightRegular, YES);
}

// Dynamic Type. The original already resolved the user's text size and the
// style's weight, so both are read back off it rather than assumed.
+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style {
    UIFont *original = %orig;
    return MGCustomFontReplace(original, MGCustomFontWeightOf(original), MGCustomFontIsItalic(original));
}

+ (UIFont *)preferredFontForTextStyle:(UIFontTextStyle)style compatibleWithTraitCollection:(UITraitCollection *)traitCollection {
    UIFont *original = %orig;
    return MGCustomFontReplace(original, MGCustomFontWeightOf(original), MGCustomFontIsItalic(original));
}

#pragma mark - Instagram's design system

+ (UIFont *)ig_systemFontOfSize:(CGFloat)size weight:(CGFloat)weight {
    return MGCustomFontReplace(%orig, weight, NO);
}

+ (UIFont *)ig_systemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightRegular, NO);
}

+ (UIFont *)ig_lightSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightLight, NO);
}

+ (UIFont *)ig_mediumSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightMedium, NO);
}

+ (UIFont *)ig_semiboldSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightSemibold, NO);
}

+ (UIFont *)ig_boldSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightBold, NO);
}

+ (UIFont *)ig_heavySystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightHeavy, NO);
}

+ (UIFont *)ig_italicSystemFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightRegular, YES);
}

+ (UIFont *)ig_systemDynamicFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightRegular, NO);
}

+ (UIFont *)ig_systemDynamicFontOfSize:(CGFloat)size weight:(CGFloat)weight {
    return MGCustomFontReplace(%orig, weight, NO);
}

+ (UIFont *)ig_lightSystemDynamicFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightLight, NO);
}

+ (UIFont *)ig_semiboldSystemDynamicFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightSemibold, NO);
}

+ (UIFont *)ig_boldSystemDynamicFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightBold, NO);
}

+ (UIFont *)ig_heavySystemDynamicFontOfSize:(CGFloat)size {
    return MGCustomFontReplace(%orig, UIFontWeightHeavy, NO);
}

%end

%end

// Installed from %ctor rather than the staged registry: fonts are requested by the
// very first view Instagram builds, long before the surface timers fire, and a label
// keeps whatever font it was built with. Installing late would leave the launch UI
// permanently on the system face.
//
// The hooks go in unconditionally and re-read the preference on every call (through
// MGFontManager's cached lookup), so turning the feature on doesn't need a second
// restart. Only the kill switch is honored here, since that one is meant to keep
// MartyGram out of the way entirely.
%ctor {
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"tools_disable_all"] || MGStabilityGuardIsSafeStartupMode())
        return;
    %init(MGCustomFontHooks);
}

// The registry entry exists so the feature appears in Hook Bisect alongside the
// others; the real installation already happened in %ctor.
void MGInstallCustomFontHooksIfEnabled(void) {
}
