#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGIGAlertActionStyle) {
    MGIGAlertActionStyleDefault = 0,
    MGIGAlertActionStyleCancel = 1,
    MGIGAlertActionStyleDestructive = 2,
};

typedef void (^MGIGAlertActionHandler)(void);
typedef void (^MGIGAlertTextHandler)(NSString *_Nullable text);

@interface MGIGAlertAction : NSObject

@property (nonatomic, copy, readonly) NSString *title;
@property (nonatomic, assign, readonly) MGIGAlertActionStyle style;
@property (nonatomic, copy, nullable, readonly) MGIGAlertActionHandler handler;

+ (instancetype)actionWithTitle:(NSString *)title
                          style:(MGIGAlertActionStyle)style
                        handler:(nullable MGIGAlertActionHandler)handler;

@end

@interface MGIGAlertPresenter : NSObject

+ (BOOL)presentAlertFromViewController:(nullable UIViewController *)presenter
                                 title:(nullable NSString *)title
                               message:(nullable NSString *)message
                               actions:(NSArray<MGIGAlertAction *> *)actions;

+ (BOOL)presentActionSheetFromViewController:(nullable UIViewController *)presenter
                                       title:(nullable NSString *)title
                                     message:(nullable NSString *)message
                                     actions:(NSArray<MGIGAlertAction *> *)actions;

+ (BOOL)presentActionSheetFromViewController:(nullable UIViewController *)presenter
                                       title:(nullable NSString *)title
                                     message:(nullable NSString *)message
                                     actions:(NSArray<MGIGAlertAction *> *)actions
                                  forceSheet:(BOOL)forceSheet;

+ (BOOL)presentTextInputAlertFromViewController:(nullable UIViewController *)presenter
                                          title:(nullable NSString *)title
                                        message:(nullable NSString *)message
                                    placeholder:(nullable NSString *)placeholder
                                    initialText:(nullable NSString *)initialText
                                autocapitalized:(BOOL)autocapitalized
                                   confirmTitle:(NSString *)confirmTitle
                                    cancelTitle:(NSString *)cancelTitle
                                   confirmStyle:(MGIGAlertActionStyle)confirmStyle
                                   confirmBlock:(MGIGAlertTextHandler)confirmBlock
                                    cancelBlock:(nullable MGIGAlertActionHandler)cancelBlock;

/// Same, with a masked field when `secure` is YES (passwords).
+ (BOOL)presentTextInputAlertFromViewController:(nullable UIViewController *)presenter
                                          title:(nullable NSString *)title
                                        message:(nullable NSString *)message
                                    placeholder:(nullable NSString *)placeholder
                                    initialText:(nullable NSString *)initialText
                                autocapitalized:(BOOL)autocapitalized
                                secureTextEntry:(BOOL)secure
                                   confirmTitle:(NSString *)confirmTitle
                                    cancelTitle:(NSString *)cancelTitle
                                   confirmStyle:(MGIGAlertActionStyle)confirmStyle
                                   confirmBlock:(MGIGAlertTextHandler)confirmBlock
                                    cancelBlock:(nullable MGIGAlertActionHandler)cancelBlock;

@end

NS_ASSUME_NONNULL_END
