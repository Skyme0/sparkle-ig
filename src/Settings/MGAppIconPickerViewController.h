#pragma once

#import <UIKit/UIKit.h>

#import "MGIconPickerViewController.h"

NS_ASSUME_NONNULL_BEGIN

@interface MGAppIconPickerViewController : MGIconPickerViewController

- (instancetype)initWithSelectedIdentifier:(nullable NSString *)selectedIdentifier
                                  onSelect:(nullable void (^)(NSString *identifier))onSelect;

@end

NS_ASSUME_NONNULL_END
