#import "MGPreferenceAvailability.h"

#import <UIKit/UIKit.h>

#import "../App/MGFlexLoader.h"
#import "../Shared/MediaPreview/MGFullScreenImageViewController.h"
#import "MGPreferences.h"

static BOOL MGIsIOSVersionAtLeast(NSString *version) {
    return [[[UIDevice currentDevice] systemVersion] compare:version options:NSNumericSearch] != NSOrderedAscending;
}

BOOL MGPrefIsAvailable(NSString *key) {
    if (key.length == 0)
        return YES;

    // The Liquid Glass pref and its tab bar mode also back the pre-iOS 26
    // "Pill-Shaped Tab Bar" toggle — the tab bar experiment gates reshape the
    // bar into the floating pill on any iOS, only the glass material is 26+.
    if ([key isEqualToString:kMGPrefInterfaceLiquidGlass] ||
        [key isEqualToString:kMGPrefInterfaceLiquidGlassTabBarMode]) {
        return YES;
    }

    // Progressive blur relies on UIScrollEdgeEffect, which only exists on iOS 26+.
    if ([key isEqualToString:kMGPrefInterfaceProgressiveBlur]) {
        return MGIsIOSVersionAtLeast(@"26.0");
    }

    if ([key isEqualToString:@"notifs_pill_liquid_glass"]) {
        return MGIsIOSVersionAtLeast(@"26.0");
    }

    // Live Text needs VisionKit's image analyzer: iOS 16+ on supported hardware.
    if ([key isEqualToString:@"general_preview_live_text"]) {
        return MGLiveTextIsSupported();
    }

    if ([key isEqualToString:kMGPrefInstantsDisableCameraControl]) {
        return MGDeviceHasCameraControl();
    }

    if ([key hasPrefix:@"tools_flex_"]) {
        return MGFlexIsBundled();
    }

    return YES;
}
