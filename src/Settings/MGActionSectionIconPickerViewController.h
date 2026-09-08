#pragma once

#import <UIKit/UIKit.h>

#import "MGIconPickerViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface MGActionSectionIconPickerViewController : MGIconPickerViewController

- (instancetype)initWithSelectedIconName:(NSString *)selectedIconName
                                onSelect:(void (^)(NSString *iconName))onSelect;

@end

NS_ASSUME_NONNULL_END
