#import <Foundation/Foundation.h>

#if MG_DEV

NS_ASSUME_NONNULL_BEGIN

// Snapshot keys. Values are NSNumber except the group and name strings;
// recorded values are -1 until the gate was first read.
static NSString *const MGLiquidGlassGateGroupKey = @"group";
static NSString *const MGLiquidGlassGateNameKey = @"name";
static NSString *const MGLiquidGlassGateInstalledKey = @"installed";
static NSString *const MGLiquidGlassGateSkippedThisLaunchKey = @"skippedNow";
static NSString *const MGLiquidGlassGateSkippedNextLaunchKey = @"skippedNext";
static NSString *const MGLiquidGlassGateInstagramValueKey = @"instagram";
static NSString *const MGLiquidGlassGateReturnedValueKey = @"returned";
static NSString *const MGLiquidGlassGateReadsKey = @"reads";

#ifdef __cplusplus
extern "C" {
#endif

/// Every gate forced Liquid Glass writes or answers, in registry order.
NSArray<NSDictionary *> *MGLiquidGlassGateSnapshot(void);
/// Leaves one gate to Instagram from the next launch on.
void MGLiquidGlassGateSetSkippedNextLaunch(NSString *name, BOOL skipped);
void MGLiquidGlassGateSetAllSkippedNextLaunch(BOOL skipped);
/// Plain-text table of the snapshot, for sharing.
NSString *MGLiquidGlassGateReport(void);
/// Readable name; a stored value and the getter reading it back share one.
NSString *MGLiquidGlassGateDisplayName(NSString *symbol);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END

#endif
