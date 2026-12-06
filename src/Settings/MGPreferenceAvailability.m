#import "MGPreferenceAvailability.h"

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "../App/MGFlexLoader.h"
#import "../Features/General/HideMuse.h"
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
    if ([key isEqualToString:kMGPrefInterfaceLiquidGlassMode] ||
        [key isEqualToString:kMGPrefInterfaceLiquidGlassTabBarMode]) {
        return YES;
    }

    // The scroll edge style relies on UIScrollEdgeEffect, which only exists on iOS 26+.
    if ([key isEqualToString:kMGPrefInterfaceScrollEdgeStyle]) {
        return MGIsIOSVersionAtLeast(@"26.0");
    }

    // Liquid Glass, and so its OLED tint choice, only exists on iOS 26+.
    if ([key isEqualToString:@"interface_oled_black_glass"]) {
        return MGIsIOSVersionAtLeast(@"26.0");
    }

    // Instagram's native UITabBarController tab bar exists from 451 on and is a
    // Liquid Glass system bar, so it needs iOS 26 and a build that ships it.
    if ([key isEqualToString:kMGPrefInterfaceNativeTabBar]) {
        static BOOL available;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            Class controllerClass = NSClassFromString(@"IGTabBarController");
            available = MGIsIOSVersionAtLeast(@"26.0") && controllerClass &&
                        class_getInstanceVariable(controllerClass, "_usesNativeTabBarController") &&
                        [controllerClass instancesRespondToSelector:NSSelectorFromString(@"_nativeTopologyIsSupportedWithExpandedSurfaces:compactSurfaces:")];
        });
        return available;
    }

    if ([key isEqualToString:@"notifs_pill_liquid_glass"]) {
        return MGIsIOSVersionAtLeast(@"26.0");
    }

    // Instagram's pill toast draws its background with Liquid Glass and has no older
    // material, so forcing it before iOS 26 leaves toasts without a background. The
    // gate it overrides exists from 450 on.
    if ([key isEqualToString:@"notifs_instagram_toast_design"]) {
        static BOOL available;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            available = MGIsIOSVersionAtLeast(@"26.0") &&
                        [NSClassFromString(@"IGDSLauncherConfig") instancesRespondToSelector:NSSelectorFromString(@"isToastM2Enabled")];
        });
        return available;
    }

    // Live Text needs VisionKit's image analyzer: iOS 16+ on supported hardware.
    if ([key isEqualToString:@"general_preview_live_text"]) {
        return MGLiveTextIsSupported();
    }

    if ([key isEqualToString:kMGPrefInstantsDisableCameraControl]) {
        return MGDeviceHasCameraControl();
    }

    // Muse doesn't exist on 410
    if ([key isEqualToString:@"general_hide_muse_share_sheet"]) {
        return MGHideMuseShareSheetIsAvailable();
    }
    if ([key isEqualToString:@"general_hide_muse_profile_button"]) {
        return MGHideMuseProfileButtonIsAvailable();
    }

    if ([key hasPrefix:@"tools_flex_"]) {
        return MGFlexIsBundled();
    }

    return YES;
}
