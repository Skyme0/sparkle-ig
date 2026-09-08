#pragma once

#import "../Shared/ActionButton/MGActionButtonConfiguration.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGEditActionsListViewController : UIViewController

- (instancetype)initWithSource:(MGActionButtonSource)source topicTitle:(NSString *)topicTitle;

@end

NS_ASSUME_NONNULL_END
