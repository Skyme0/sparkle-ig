#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGActionDescriptor : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconName;

+ (instancetype)descriptorWithIdentifier:(NSString *)identifier
                                   title:(NSString *)title
                                iconName:(NSString *)iconName;

+ (nullable instancetype)descriptorForIdentifier:(NSString *)identifier;
+ (NSArray<MGActionDescriptor *> *)availableSectionIconDescriptors;

@end

FOUNDATION_EXPORT NSString *MGActionDescriptorDisplayTitle(NSString *identifier, NSString *_Nullable topicTitle);
FOUNDATION_EXPORT NSString *MGActionDescriptorIconName(NSString *identifier);

NS_ASSUME_NONNULL_END
