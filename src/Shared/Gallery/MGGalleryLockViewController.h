#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class MGGalleryManager;

typedef NS_ENUM(NSInteger, MGGalleryLockMode) {
    MGGalleryLockModeUnlock = 0,     // Verify the existing passcode.
    MGGalleryLockModeSetPasscode,    // Enter + confirm a new passcode.
    MGGalleryLockModeChangePasscode, // Verify old + enter + confirm a new passcode.
};

/// Modal 4-6 digit passcode keypad used to unlock the gallery or set/change the passcode.
@interface MGGalleryLockViewController : UIViewController

@property (nonatomic, assign) MGGalleryLockMode mode;

/// Called with YES when the user successfully completes the flow, NO if cancelled.
@property (nonatomic, copy, nullable) void (^completion)(BOOL success);

/// Presents the unlock flow, trying biometrics first if available, otherwise the passcode keypad.
+ (void)presentUnlockFromViewController:(UIViewController *)presenter
                             completion:(void (^)(BOOL success))completion;

/// Presents the passcode keypad for the given mode.
+ (void)presentMode:(MGGalleryLockMode)mode
    fromViewController:(UIViewController *)presenter
            completion:(void (^)(BOOL success))completion;

/// Reuses the keypad for another independent passcode manager, such as Settings.
+ (void)presentUnlockForManager:(MGGalleryManager *)manager
             fromViewController:(UIViewController *)presenter
                     completion:(void (^)(BOOL success))completion;

+ (void)presentMode:(MGGalleryLockMode)mode
            forManager:(MGGalleryManager *)manager
    fromViewController:(UIViewController *)presenter
            completion:(void (^)(BOOL success))completion;

@end

NS_ASSUME_NONNULL_END
