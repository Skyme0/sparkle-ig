#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const kMGPrefInterfaceLiquidGlass;
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceLiquidGlassTabBarMode;
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceProgressiveBlur;
FOUNDATION_EXPORT NSString *const kMGPrefInstantsDisableCameraControl;

#ifdef __cplusplus
extern "C" {
#endif

NSString *MGPrefActionButtonConfigKey(NSString *topicKey);
NSString *MGPrefActionButtonDefaultActionKey(NSString *topicKey);
NSString *MGPrefActionButtonBulkDownloadKey(NSString *topicKey);
NSString *MGPrefActionButtonBulkCopyKey(NSString *topicKey);
NSString *MGPrefNotificationKey(NSString *identifier);
NSString *MGPrefNotificationHapticKey(NSString *identifier);

/// YES on iPhone models that have the hardware Camera Control button
/// (iPhone 16/17 families, excluding iPhone 16e which lacks it).
BOOL MGDeviceHasCameraControl(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
