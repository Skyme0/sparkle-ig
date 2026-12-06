#import "MGDeletedMessagesModels.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGDeletedMessagesUserDetailViewController : UIViewController
- (instancetype)initWithGroup:(MGDeletedMessageGroup *)group ownerPK:(nullable NSString *)ownerPK;
@end

NS_ASSUME_NONNULL_END
