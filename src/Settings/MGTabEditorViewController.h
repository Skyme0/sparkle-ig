#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// NEW badge item for the per-tab hold shortcuts drawn on this page.
FOUNDATION_EXPORT NSString *const MGTabEditorNewItemHolds;
/// NEW badge item for the System Tab Bar switch drawn on this page.
FOUNDATION_EXPORT NSString *const MGTabEditorNewItemSystemTabBar;

/// Whether Instagram runs the system tab bar by itself (the foldable iPhone),
/// where the appearance and swipe rows cannot apply and are left off the page.
FOUNDATION_EXPORT BOOL MGTabEditorInstagramOwnsSystemTabBar(void);

@interface MGTabEditorViewController : UIViewController
@end

NS_ASSUME_NONNULL_END
