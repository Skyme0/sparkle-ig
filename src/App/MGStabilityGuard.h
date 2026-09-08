#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT void MGStabilityGuardBeginLaunch(void);
FOUNDATION_EXPORT void MGStabilityGuardMarkHooksFinished(void);
FOUNDATION_EXPORT BOOL MGStabilityGuardIsSafeStartupMode(void);
FOUNDATION_EXPORT void MGStabilityGuardReset(void);

// Explains safe startup mode to the user and offers to turn it off. No-op when
// safe mode is inactive. Must be called on the main thread, once the app is
// active — safe mode otherwise looks like MartyGram silently doing nothing.
FOUNDATION_EXPORT void MGStabilityGuardPresentSafeModeAlertIfNeeded(void);

NS_ASSUME_NONNULL_END
