#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

FOUNDATION_EXPORT NSString *const kMGPrefToolsDebugButton;

// The debug button's reports.
FOUNDATION_EXPORT NSString *MGDiagnosticsScreenReport(BOOL includeText);
FOUNDATION_EXPORT NSString *MGDiagnosticsHierarchyReport(BOOL includeText);
// point is in the screen's coordinate space.
FOUNDATION_EXPORT NSString *MGDiagnosticsInspectReport(CGPoint point, BOOL includeText, UIView *_Nullable *_Nullable selectedView);
#if MG_DEV
// Backgrounds on screen and in the keyboard, grouped by resolved value.
FOUNDATION_EXPORT NSString *MGDiagnosticsColorReport(void);
#endif

// Shows or removes the floating debug button to match the preference.
FOUNDATION_EXPORT void MGDebugButtonRefresh(void);
FOUNDATION_EXPORT BOOL MGDebugButtonOwnsWindow(UIWindow *window);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
