#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@class MGAutoSaveFilterConfig;

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// Who Manually Mark Seen applies to, keyed by author pk.
///
/// The mode follows the Manually Mark Seen switch, the same way the stories list does:
/// with the switch on every author is held unseen except the Excluded Users, and with it
/// off only the Included Users are. Keyed by pk because a snap's media PK already ends in
/// its author's pk (`<mediaId>_<userPK>`), so the check needs no model read at all.
MGAutoSaveFilterConfig *MGInstantsManualSeenUsersConfig(void);

/// The Manually Mark Seen switch. YES means the list holds exclusions.
BOOL MGInstantsManualSeenAllUsersMode(void);
/// YES when the switch is on and nobody is excluded, the case where every seen mark can be
/// blocked wholesale.
BOOL MGInstantsManualSeenCoversEveryone(void);
/// Entries in the list for the current mode.
NSUInteger MGInstantsManualSeenUserCount(void);
/// Resolves mode and list for one author. A nil pk counts as an unlisted author.
BOOL MGInstantsManualSeenAppliesToAuthorPK(NSString *_Nullable authorPK);

typedef BOOL (^MGInstantsManualSeenAuthorTest)(NSString *_Nullable authorPK);
/// Same answer as `MGInstantsManualSeenAppliesToAuthorPK`, with mode and list read once, for
/// loops that check many snaps in one pass.
MGInstantsManualSeenAuthorTest MGInstantsManualSeenMakeAuthorTest(void);

/// The action menu only knows the author's username (read off the label), so these match list
/// entries by username, which every entry stores beside its pk.
BOOL MGInstantsManualSeenAppliesToUsername(NSString *_Nullable username);
/// "Start Marking Instants Seen" while the author is held, "Stop Marking Instants Seen" while
/// they are not. Nil without a username, which hides the action.
NSString *_Nullable MGInstantsManualSeenActionTitleForUsername(NSString *_Nullable username);
NSString *_Nullable MGInstantsManualSeenConfirmationMessageForUsername(NSString *_Nullable username);
/// Flips the author between held and not held by adding or removing their list entry. Adding
/// needs the pk: taken from the service announcements when known, otherwise looked up, which
/// is why this completes asynchronously. Always completes on the main queue.
void MGInstantsToggleManualSeenForUsername(NSString *_Nullable username,
                                            void (^completion)(BOOL ok, NSString *_Nullable title, NSString *_Nullable subtitle));

NSString *MGInstantsManualSeenListTitle(void);
UIViewController *MGInstantsManualSeenListViewController(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
