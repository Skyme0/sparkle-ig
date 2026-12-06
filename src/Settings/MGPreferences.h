#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// "follow" lets Instagram decide, "on" and "off" force Liquid Glass either way.
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceLiquidGlassMode;
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceLiquidGlassTabBarMode;
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceNativeTabBar;
FOUNDATION_EXPORT NSString *const kMGPrefInterfaceScrollEdgeStyle;
/// Posted after the scroll edge style changes so on-screen views re-apply it.
FOUNDATION_EXPORT NSNotificationName const MGScrollEdgeStyleDidChangeNotification;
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
