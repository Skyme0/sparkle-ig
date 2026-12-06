#import <UIKit/UIKit.h>

#import "../Shared/ActionButton/ActionButtonCore.h"

NS_ASSUME_NONNULL_BEGIN

NSString *MGActionButtonDefaultActionIdentifierForSource(MGActionButtonSource source);
NSString *MGActionButtonDefaultActionTitleForSource(MGActionButtonSource source);
NSString *MGActionButtonDefaultActionIconNameForSource(MGActionButtonSource source);

@interface MGActionButtonDefaultActionPickerViewController : UIViewController

- (instancetype)initWithSource:(MGActionButtonSource)source;

@end

NS_ASSUME_NONNULL_END
