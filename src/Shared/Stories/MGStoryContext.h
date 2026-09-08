#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGStoryContext : NSObject
@property (nonatomic, weak, nullable) UIView *overlayView;
@property (nonatomic, weak, nullable) UIViewController *viewerController;
@property (nonatomic, strong, nullable) id sectionController;
@property (nonatomic, strong, nullable) id markSeenTarget;
@property (nonatomic, strong, nullable) id media;
@property (nonatomic, strong, nullable) NSArray *allMedia;
@property (nonatomic, assign) NSInteger currentIndex;
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, copy, nullable) NSString *fullName;
@property (nonatomic, strong, nullable) NSURL *storyURL;
@end

#ifdef __cplusplus
extern "C" {
#endif

void MGStorySetActiveOverlay(UIView *_Nullable overlayView);
UIView *_Nullable MGStoryActiveOverlay(void);
MGStoryContext *_Nullable MGStoryContextFromOverlay(UIView *_Nullable overlayView);
MGStoryContext *_Nullable MGStoryContextFromView(UIView *_Nullable view);
MGStoryContext *_Nullable MGStoryContextFromMedia(id _Nullable media);
BOOL MGStoryMarkContextAsSeen(MGStoryContext *_Nullable context);
void MGStoryAdvanceContextIfNeeded(MGStoryContext *_Nullable context, NSString *_Nullable advancePrefKey);

NSString *_Nullable MGStoryUsernameForContext(MGStoryContext *_Nullable context);
NSString *_Nullable MGStoryFullNameForContext(MGStoryContext *_Nullable context);
NSURL *_Nullable MGStoryURLForContext(MGStoryContext *_Nullable context);
NSString *_Nullable MGStoryMediaIdentifierForContext(MGStoryContext *_Nullable context);

BOOL MGStoryManualSeenAppliesToContext(MGStoryContext *_Nullable context);
NSArray *MGStoryManualSeenUserList(BOOL manualSeenEnabled);
void MGStorySetManualSeenUserList(NSArray *users, BOOL manualSeenEnabled);
BOOL MGStoryManualSeenListContainsUser(NSString *_Nullable pk, BOOL manualSeenEnabled);
NSString *_Nullable MGStoryUserPKFromMediaObject(id _Nullable media);
NSString *MGStoryManualSeenListTitle(BOOL manualSeenEnabled);
UIViewController *MGStoryManualSeenListViewController(void);
NSString *_Nullable MGStoryCurrentUserRuleActionTitle(MGStoryContext *_Nullable context);
NSString *_Nullable MGStoryCurrentUserRuleConfirmationTitle(MGStoryContext *_Nullable context);
NSString *_Nullable MGStoryCurrentUserRuleConfirmationMessage(MGStoryContext *_Nullable context);
BOOL MGStoryToggleCurrentUserRule(MGStoryContext *_Nullable context, NSString *_Nullable *_Nullable notificationTitle, NSString *_Nullable *_Nullable notificationSubtitle);
void MGStoryToggleUserRuleForPK(NSString *pk, NSString *username, NSString *_Nullable fullName, NSString *_Nullable profilePicUrl);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
