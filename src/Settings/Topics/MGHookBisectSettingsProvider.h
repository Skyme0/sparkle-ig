#import <Foundation/Foundation.h>

@class MGSetting;

/// Diagnostic page: switch individual hook installers off for the next launch,
/// to bisect a crash or a performance regression down to one installer. Backed
/// by MGHookBisect (src/App/MGHookBisect.h).
@interface MGHookBisectSettingsProvider : NSObject
+ (MGSetting *)rootSetting;
@end
