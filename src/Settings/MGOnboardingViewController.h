#import "../Shared/UI/MGPagedSheetViewController.h"

NS_ASSUME_NONNULL_BEGIN

/// Multi-step first-run introduction shown the first time the user opens MartyGram
/// settings. A thin subclass of `MGPagedSheetViewController` supplying the intro
/// pages; present it with `+presentFromViewController:onFinish:` and stamp the
/// first-run default from the `onFinish` block.
@interface MGOnboardingViewController : MGPagedSheetViewController
@end

NS_ASSUME_NONNULL_END
