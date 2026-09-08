#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Installs optional feature hooks after MartyGram defaults have been registered.
/// Installers must be idempotent and avoid constructing feature UI or opening persistent stores.
FOUNDATION_EXPORT void MGInstallEnabledFeatureHooks(void);
FOUNDATION_EXPORT void MGInstallLaunchCriticalHooks(void);
FOUNDATION_EXPORT void MGInstallFeedSurfaceHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallStorySurfaceHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallReelsSurfaceHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallMessagesSurfaceHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallProfileSurfaceHooksIfNeeded(void);
FOUNDATION_EXPORT void MGInstallGeneralUIHooksIfNeeded(void);

NS_ASSUME_NONNULL_END
