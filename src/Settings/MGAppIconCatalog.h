#pragma once

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGAppIconItem : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSArray<NSString *> *iconFiles;
@property (nonatomic) BOOL isPrimary;

@end

@interface MGAppIconCatalog : NSObject

+ (NSArray<MGAppIconItem *> *)availableAppIcons;
+ (nullable MGAppIconItem *)currentAppIcon;
+ (NSString *)currentAppIconIdentifier;
+ (nullable MGAppIconItem *)appIconWithIdentifier:(nullable NSString *)identifier;
+ (nullable UIImage *)imageForAppIcon:(MGAppIconItem *)item;

/// Previews of an icon that restyles itself with the system appearance:
/// default, dark, and clear (which itself follows the current appearance).
/// Nil for icons that ship as one image.
+ (nullable NSArray<UIImage *> *)appearancePreviewImagesForAppIcon:(MGAppIconItem *)item;

/// Persist the user's chosen icon so the picker stays accurate even when
/// UIApplication.alternateIconName reads nil on re-signed/injected builds.
+ (void)setStoredSelectedIdentifier:(nullable NSString *)identifier;

/// Applies the persisted icon selection to the live app icon when it differs
/// from what's currently active. Used after a settings import, where the pref
/// is restored but UIApplication still shows the old icon (otherwise the user
/// would have to re-pick the icon to actually apply it).
+ (void)applyStoredIconIfNeeded;

/// The icon the user picked in MartyGram, or nil when they never picked one.
/// An empty string means they picked the default icon.
+ (nullable NSString *)storedSelectedIdentifier;

/// Changes the live app icon on MartyGram's behalf. Every MartyGram-initiated icon
/// write goes through here so the reset guard lets it pass.
+ (void)setSystemAlternateIconName:(nullable NSString *)name
                        completion:(nullable void (^)(NSError *_Nullable error))completion;

/// YES while a write from `setSystemAlternateIconName:completion:` is on the stack.
+ (BOOL)isPerformingOwnedIconWrite;

@end

NS_ASSUME_NONNULL_END
