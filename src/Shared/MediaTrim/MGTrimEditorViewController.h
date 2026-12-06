#import <UIKit/UIKit.h>

#import "MGTrimConfiguration.h"
#import "MGTrimResult.h"

NS_ASSUME_NONNULL_BEGIN

@class MGTrimEditorViewController;

/// Full-screen media trim editor: preview + filmstrip scrubber + in/out handles
/// + optional single-frame mode. On confirm it renders a temp file and reports
/// an `MGTrimResult`. The editor never saves — the caller routes the result.
@interface MGTrimEditorViewController : UIViewController

@property (nonatomic, copy, nullable) void (^completion)(MGTrimResult *_Nullable result);

- (instancetype)initWithConfiguration:(MGTrimConfiguration *)configuration;

/// Convenience: build, present full-screen from `presenter`, and report the
/// result (nil on cancel) via `completion`.
+ (void)presentWithConfiguration:(MGTrimConfiguration *)configuration
                            from:(UIViewController *)presenter
                      completion:(nullable void (^)(MGTrimResult *_Nullable result))completion;

@end

NS_ASSUME_NONNULL_END
