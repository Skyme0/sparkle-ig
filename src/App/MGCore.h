#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, MGSurface) {
    MGSurfaceGeneralUI = 0,
    MGSurfaceFeed,
    MGSurfaceStories,
    MGSurfaceReels,
    MGSurfaceMessages,
    MGSurfaceProfile,
};

#ifdef __cplusplus
extern "C" {
#endif

FOUNDATION_EXPORT void MGCoreRegisterBootstrapDefaults(void);
FOUNDATION_EXPORT void MGCoreRegisterDefaults(void);
FOUNDATION_EXPORT NSDictionary<NSString *, id> *MGCoreRegisteredDefaults(void);
FOUNDATION_EXPORT void MGCoreInstallLaunchCriticalHooks(void);
FOUNDATION_EXPORT void MGCoreInstallSurfaceHooks(MGSurface surface);
FOUNDATION_EXPORT void MGCoreShowSettingsIfNeeded(UIWindow *window);

/// YES until the user has ever completed first-run onboarding (i.e. `app_first_run`
/// has never been stamped). Onboarding shows once, on the very first run — not on
/// later version bumps; upgraders get the What's New sheet instead.
FOUNDATION_EXPORT BOOL MGCoreOnboardingPending(void);

/// YES when the user has been onboarded but hasn't yet seen the What's New sheet for
/// the current `MGVersionString` (including upgraders who predate the feature).
FOUNDATION_EXPORT BOOL MGCoreWhatsNewPending(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
