#import "../Shared/ActionButton/ActionButtonCore.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGBulkActionMenuEditViewController : UIViewController

- (instancetype)initWithTitle:(NSString *)title
                       source:(MGActionButtonSource)source
             supportedActions:(NSArray<NSString *> *)supportedActions
            configuredActions:(NSArray<NSString *> *)configuredActions
                       onSave:(void (^)(NSArray<NSString *> *actions))onSave;

@end

NS_ASSUME_NONNULL_END
