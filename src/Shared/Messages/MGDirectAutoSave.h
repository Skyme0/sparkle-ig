#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGAutoSaveFilterConfig, MGDirectThreadContext;

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// This surface's filter: mode + dual lists, keyed by thread id (so group chats work
/// and a per-message author never has to be resolved). Its own lists -- auto-saving a
/// chat is unrelated to whether it's marked seen.
MGAutoSaveFilterConfig *MGDirectAutoSaveFilterConfig(void);

BOOL MGDirectAutoSaveAllChatsMode(void);
NSString *MGDirectAutoSaveListTitle(void);
BOOL MGDirectAutoSaveAppliesToThread(NSString *_Nullable threadId);
UIViewController *MGDirectAutoSaveListViewController(void);
/// One-line state for the Downloads > Auto-Save surfaces row.
NSString *MGDirectAutoSaveSettingsSummary(void);

/// Called from the visual-message viewer whenever it displays an item. Cheap no-op
/// unless the feature is on, the thread qualifies, and the item is both new to this
/// session and absent from the Gallery.
void MGDirectAutoSaveConsiderController(UIViewController *_Nullable controller);
/// Clears the per-session dedupe set when the viewer is dismissed.
void MGDirectAutoSaveViewerSessionDidEnd(void);

/// Current-thread rule, for the DM viewer's action menu.
BOOL MGDirectAutoSaveAppliesToCurrentThread(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectAutoSaveCurrentThreadActionTitle(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectAutoSaveCurrentThreadConfirmationTitle(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectAutoSaveCurrentThreadConfirmationMessage(MGDirectThreadContext *_Nullable context);
BOOL MGDirectToggleAutoSaveCurrentThread(MGDirectThreadContext *_Nullable context,
                                          NSString *_Nullable *_Nullable notificationTitle,
                                          NSString *_Nullable *_Nullable notificationSubtitle);

/// The whole user-facing flow for the current-thread rule: confirm, toggle, report.
/// Both entry points -- the DM viewer's action button and the eye button menu -- go
/// through here so their wording and confirmation behaviour can't drift apart.
void MGDirectPresentAutoSaveThreadRuleToggle(MGDirectThreadContext *_Nullable context);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
