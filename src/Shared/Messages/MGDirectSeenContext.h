#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class MGUserListItem;

@interface MGDirectThreadContext : NSObject
@property (nonatomic, copy, nullable) NSString *threadId;
@property (nonatomic, copy, nullable) NSString *threadName;
@property (nonatomic, assign) BOOL isGroup;
@property (nonatomic, copy) NSArray<NSDictionary *> *users;
@property (nonatomic, copy, nullable) NSString *groupPhotoUrl;
@end

#ifdef __cplusplus
extern "C" {
#endif

MGDirectThreadContext *_Nullable MGDirectThreadContextFromSource(id _Nullable source);
MGDirectThreadContext *_Nullable MGDirectThreadContextFromInboxViewModel(id _Nullable viewModel);
NSDictionary *_Nullable MGDirectThreadEntryFromContext(MGDirectThreadContext *_Nullable context);

/// Human-readable name for a thread: its own title, else the participants' names, else
/// nil. Callers own the "no name at all" fallback, since it reads differently in a list
/// row ("Unknown Chat") than in a sentence ("this chat"). Both DM thread lists and every
/// current-thread prompt name threads through here so they can never disagree.
NSString *_Nullable MGDirectDisplayNameForThreadEntry(NSDictionary *_Nullable entry);

/// Handle-first name for a thread: "@username" for a 1:1, the group's own title for a
/// group. MartyGram's lists render handles, so anything else in MartyGram's UI that names a
/// chat uses this rather than switching to display names halfway through a flow.
NSString *_Nullable MGDirectHandleNameForThreadEntry(NSDictionary *_Nullable entry);
NSString *_Nullable MGDirectHandleNameForThreadContext(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectDisplayNameForThreadContext(MGDirectThreadContext *_Nullable context);

/// Row-tap behaviour shared by every DM thread list: a 1:1 opens the partner's profile,
/// a group does nothing (it has no single profile to open, and its name is not a handle).
void MGDirectOpenProfileForThreadEntry(NSDictionary *_Nullable entry);

/// The row every DM thread list shows for a chat: avatar, handle and name for a 1:1,
/// the group's title and roster for a group. `representedObject` is the entry.
MGUserListItem *MGDirectUserListItemForThreadEntry(NSDictionary *entry);

/// "N participants" for a group thread; nil for a 1:1 or when the roster is unknown.
/// Instagram's stored roster excludes the current user, so the count adds you back.
NSString *_Nullable MGDirectParticipantSubtitleForThreadEntry(NSDictionary *_Nullable entry);

void MGDirectSetActiveThreadContext(MGDirectThreadContext *_Nullable context);
MGDirectThreadContext *_Nullable MGDirectActiveThreadContext(void);

NSArray<NSDictionary *> *MGDirectManualSeenThreadList(BOOL manualSeenEnabled);
void MGDirectSetManualSeenThreadList(NSArray<NSDictionary *> *threads, BOOL manualSeenEnabled);
BOOL MGDirectManualSeenListContainsThreadId(NSString *_Nullable threadId, BOOL manualSeenEnabled);
void MGDirectAddOrUpdateManualSeenThreadEntry(NSDictionary *entry, BOOL manualSeenEnabled);
void MGDirectRemoveManualSeenThreadId(NSString *threadId, BOOL manualSeenEnabled);
NSString *MGDirectManualSeenListTitle(BOOL manualSeenEnabled);
NSUInteger MGDirectManualSeenThreadCount(BOOL manualSeenEnabled);
UIViewController *MGDirectManualSeenListViewController(void);
NSDictionary *_Nullable MGDirectManualSeenThreadEntryForUserPK(NSString *_Nullable pk, BOOL manualSeenEnabled);

BOOL MGDirectManualSeenAppliesToSource(id _Nullable source);
BOOL MGDirectShouldShowSeenButtonForSource(id _Nullable source);
NSString *_Nullable MGDirectCurrentThreadRuleActionTitle(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectCurrentThreadRuleConfirmationTitle(MGDirectThreadContext *_Nullable context);
NSString *_Nullable MGDirectCurrentThreadRuleConfirmationMessage(MGDirectThreadContext *_Nullable context);
BOOL MGDirectToggleCurrentThreadRule(MGDirectThreadContext *_Nullable context, NSString *_Nullable *_Nullable notificationTitle, NSString *_Nullable *_Nullable notificationSubtitle);

extern BOOL MGDirectSeenDebugPrintEnabled;

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
