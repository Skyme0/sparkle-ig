#pragma once

#import "../Shared/ActionButton/MGActionButtonConfiguration.h"
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGActionSectionEditViewController : UIViewController

- (instancetype)initWithConfiguration:(MGActionButtonConfiguration *)configuration
                    sectionIdentifier:(NSString *)sectionIdentifier
                             onChange:(dispatch_block_t)onChange;

@end

NS_ASSUME_NONNULL_END
