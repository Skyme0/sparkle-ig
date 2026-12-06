#import <UIKit/UIKit.h>

#import "MGFakeLocation.h"

NS_ASSUME_NONNULL_BEGIN

/// Map picker for a fake location: pan the map under a fixed pin, or search for a
/// place. Hands the chosen place back and leaves storing it to the caller, so the
/// same screen serves "use this location" and "add a saved place".
@interface MGFakeLocationPickerViewController : UIViewController

@property (nonatomic, copy, nullable) void (^completion)(MGFakeLocationPlace *place);

- (instancetype)initWithInitialPlace:(nullable MGFakeLocationPlace *)place title:(NSString *)title;

/// Wraps a picker in MartyGram's modal chrome and presents it from the frontmost
/// controller above `presenter`.
+ (void)presentFromViewController:(nullable UIViewController *)presenter
                     initialPlace:(nullable MGFakeLocationPlace *)place
                            title:(NSString *)title
                       completion:(void (^)(MGFakeLocationPlace *place))completion;

@end

NS_ASSUME_NONNULL_END
