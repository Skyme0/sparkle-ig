#import "../../InstagramHeaders.h"
#import "MGStrings.h"
#import "../../Utils.h"

#import <objc/message.h>
#import <objc/runtime.h>

////////////////////////////////////////////////////////

#define CONFIRMFOLLOW(orig)                                                     \
    if ([MGUtils getBoolPref:@"profile_confirm_follow"]) {                     \
        MGLog(@"General", @"[MartyGram] Confirm follow triggered");              \
                                                                                \
        [MGUtils                                                               \
            showConfirmation:^(void) {                                          \
                orig;                                                           \
            }                                                                   \
                       title:MGL(@"PROFILE_CONFIRMATION_CONFIRM_FOLLOW_TITLE")                                  \
                     message:MGL(@"GENERAL_FOLLOW_CONFIRM_FOLLOW_ACCOUNT_CONFIRMATION_MESSAGE")]; \
    } else {                                                                    \
        return orig;                                                            \
    }

////////////////////////////////////////////////////////

// IG 442 rebuilt the follow controller in Swift. The class moved to its mangled runtime name, the
// tap handlers lost their underscore prefix, and the `user` property is no longer exposed to the
// Objective-C runtime: only a `_user` ivar survives. KVC against a Swift instance throws, so the
// ivar is read directly. Returns -1 when the layout is unrecognisable, which suppresses both
// prompts rather than wording the wrong one.
static NSInteger MGFollowControllerStatus(id controller) {
    id user = [MGUtils getIvarForObj:controller name:"_user"];
    if (![user respondsToSelector:@selector(followStatus)]) {
        MGLog(@"General", @"[MartyGram] Follow confirm: no readable user on %@<%p>",
               NSStringFromClass([controller class]),
               controller);
        return -1;
    }

    return ((IGUser *)user).followStatus;
}

// A confirmed unfollow can travel through more than one hooked layer before it reaches the network
// call, so the answer is carried down the stack and the prompt stays at one per action. Every hop
// below is synchronous and driven from the main thread, so a plain flag is enough.
static BOOL mg_unfollowConfirmed = NO;

static void MGConfirmUnfollowElseRestore(void (^perform)(void), void (^restore)(void)) {
    if (mg_unfollowConfirmed || ![MGUtils getBoolPref:@"profile_confirm_unfollow"]) {
        perform();
        return;
    }

    [MGUtils
        showConfirmation:^(void) {
            mg_unfollowConfirmed = YES;
            perform();
            mg_unfollowConfirmed = NO;
        }
           cancelHandler:restore
                   title:MGL(@"PROFILE_CONFIRMATION_CONFIRM_UNFOLLOW_TITLE")
                 message:MGL(@"GENERAL_FOLLOW_CONFIRM_UNFOLLOW_ACCOUNT_CONFIRMATION_MESSAGE")];
}

static void MGConfirmUnfollow(void (^perform)(void)) {
    MGConfirmUnfollowElseRestore(perform, nil);
}

// Follow buttons toggle, so the same tap starts or ends a follow depending on the account's current
// state. The prompt has to be worded from that state rather than from the button that was tapped,
// or ending a follow is announced as starting one.
static void MGConfirmFollowToggle(BOOL isFollowing, void (^perform)(void)) {
    if (isFollowing) {
        MGConfirmUnfollow(perform);
        return;
    }

    if (![MGUtils getBoolPref:@"profile_confirm_follow"]) {
        perform();
        return;
    }

    MGLog(@"General", @"[MartyGram] Confirm follow triggered");
    [MGUtils showConfirmation:perform
                         title:MGL(@"PROFILE_CONFIRMATION_CONFIRM_FOLLOW_TITLE")
                       message:MGL(@"GENERAL_FOLLOW_CONFIRM_FOLLOW_ACCOUNT_CONFIRMATION_MESSAGE")];
}

// Status 2 is the only state in which a tap begins a follow; anything else undoes one. An account
// that cannot be read keeps the follow wording rather than claiming an unfollow that may not happen.
static BOOL MGUserIsFollowed(id user) {
    if (![user respondsToSelector:@selector(followStatus)])
        return NO;

    return ((IGUser *)user).followStatus != 2;
}

// Some buttons carry their own state instead of the account, which is cheaper and survives the
// account model being unreachable from the button.
static BOOL MGButtonReportsFollowing(id button) {
    if (![button respondsToSelector:@selector(isFollowing)])
        return NO;

    return ((BOOL (*)(id, SEL))objc_msgSend)(button, @selector(isFollowing));
}

static id MGObjectForKnownSelector(id target, SEL selector) {
    if (![target respondsToSelector:selector])
        return nil;

    return ((id (*)(id, SEL))objc_msgSend)(target, selector);
}

// Suggested account rows keep the account behind a featured user wrapper, on both the row and the
// button inside it.
static id MGFeaturedUserFromOwner(id owner) {
    return MGObjectForKnownSelector(MGObjectForKnownSelector(owner, @selector(userInfo)),
                                     @selector(user));
}

// While following, tapping the button opens the relationship sheet rather than unfollowing on the
// spot, and that sheet carries its own Unfollow row which is confirmed where it is selected. Only
// the surfaces where the tap itself ends the follow are confirmed here. IG 448 dropped the
// Objective-C accessor and kept the flag as a plain Swift stored Bool, so the ivar is read directly
// when the getter is gone; missing it would prompt on the tap and again on the sheet's row.
static BOOL MGFollowControllerOpensRelationshipSheet(id controller) {
    if ([controller respondsToSelector:@selector(canShowRelationshipSheetWhenFollowing)])
        return ((id<MGFollowControlling>)controller).canShowRelationshipSheetWhenFollowing;

    Ivar flag = controller ? class_getInstanceVariable(object_getClass(controller), "canShowRelationshipSheetWhenFollowing") : NULL;
    if (!flag)
        return NO;

    return ((const uint8_t *)(__bridge const void *)controller)[ivar_getOffset(flag)] & 1;
}

// A few surfaces, notifications among them, configure the follow control to turn into a Message
// button once the account is already followed. The control keeps its follow identity there, down to
// its accessibility identifier, and only its title changes, so a tap still arrives at the handlers
// below even though it opens a thread instead of ending the follow. Confirming an unfollow there
// asks about something the tap will never do. The title itself is localized and cannot be matched,
// so the surface is read from the flag that put the button in that mode: newer builds expose it on
// the controller, and older ones keep it inside an opaque view configuration, where the direct
// reply presenter stands in for it because it is only wired up on the surfaces that can open a
// thread from this button.
static BOOL MGFollowControllerTapOpensMessage(id controller) {
    if ([controller respondsToSelector:@selector(showMessageButtonWhenFollowing)])
        return ((id<MGFollowControlling>)controller).showMessageButtonWhenFollowing;

    return [MGUtils getIvarForObj:controller name:"_directReplyToAuthorPresenter"] != nil ||
           [MGUtils getIvarForObj:controller name:"directReplyToAuthorPresenter"] != nil;
}

// The Swift controller reaches performUnfollow through internal Swift dispatch, which never goes
// through objc_msgSend, so a swizzle on it cannot see a tap-driven unfollow. The tap handlers are
// target-action entry points from UIKit and therefore still dispatch normally, so both prompts are
// raised here. Status 2 is the only state in which a tap begins a follow; anything else undoes one.
#define CONFIRMFOLLOWTAP(orig)                                                              \
    {                                                                                       \
        NSInteger status = MGFollowControllerStatus(self);                                 \
                                                                                            \
        if (status == 2) {                                                                  \
            CONFIRMFOLLOW(orig);                                                            \
        } else if (status >= 0 && !MGFollowControllerOpensRelationshipSheet(self) &&       \
                   !MGFollowControllerTapOpensMessage(self)) {                             \
            MGConfirmUnfollow(^(void) {                                                    \
                orig;                                                                       \
            });                                                                             \
        } else {                                                                            \
            return orig;                                                                    \
        }                                                                                   \
    }

////////////////////////////////////////////////////////

// Follow button on profile page
%group MGFollowConfirmHooks

%hook IGFollowController
- (void)_didPressFollowButton {
    // Get user follow status (check if already following user)
    NSInteger UserFollowStatus = self.user.followStatus;

    // Only show confirm dialog if user is not following
    if (UserFollowStatus == 2) {
        CONFIRMFOLLOW(%orig);
    } else {
        return %orig;
    }
}

// Unfollow from profile action sheet
- (void)_performUnfollow {
    MGConfirmUnfollow(^(void) {
        %orig;
    });
}
%end

// Follow button on discover people page
%hook IGDiscoverPeopleButtonGroupView
- (void)_onFollowButtonTapped:(id)arg1 {
    CONFIRMFOLLOW(%orig);
}
// The Following state of the same button, which ends the follow.
- (void)_onFollowingButtonTapped:(id)arg1 {
    MGConfirmUnfollow(^(void) {
        %orig;
    });
}
%end

// Suggested for you (home feed & profile) follow button
%hook IGHScrollAYMFCell
- (void)_didTapAYMFActionButton {
    MGConfirmFollowToggle(MGUserIsFollowed(MGFeaturedUserFromOwner(self)), ^(void) {
        %orig;
    });
}
%end
%hook IGHScrollAYMFActionButton
- (void)_didTapTextActionButton {
    MGConfirmFollowToggle(MGUserIsFollowed(MGFeaturedUserFromOwner(self)), ^(void) {
        %orig;
    });
}
%end

// Follow button on reels, which follows and unfollows in place without opening a sheet
%hook IGUnifiedVideoFollowButton
- (void)_hackilyHandleOurOwnButtonTaps:(id)arg1 event:(id)arg2 {
    MGConfirmFollowToggle(MGButtonReportsFollowing(self), ^(void) {
        %orig;
    });
}
%end

// Follow text on profile (when collapsed into top bar). Tapping it while already following opens
// the relationship sheet, which confirms its own Unfollow row, so only the follow is prompted here.
%hook IGProfileViewController
- (void)navigationItemsControllerDidTapHeaderFollowButton:(id)arg1 {
    if (MGUserIsFollowed(MGObjectForKnownSelector(self, @selector(user)))) {
        return %orig;
    }

    CONFIRMFOLLOW(%orig);
}
%end

// Follow button on suggested friends (in story section)
%hook IGStorySectionController
- (void)followButtonTapped:(id)arg1 cell:(id)arg2 {
    CONFIRMFOLLOW(%orig);
}
%end

// Follow all button in group chats (3+ members) people view
static void (*orig_listSectionController)(id, SEL, id, id);

static void hooked_listSectionController(id self, SEL _cmd, id arg1, id arg2) {
    if ([MGUtils getBoolPref:@"profile_confirm_follow"]) {

        [MGUtils
            showConfirmation:^{
                orig_listSectionController(self, _cmd, arg1, arg2);
            }
                       title:MGL(@"GENERAL_FOLLOW_CONFIRM_CONFIRM_FOLLOW_TEXT")
                     message:MGL(@"GENERAL_FOLLOW_CONFIRM_FOLLOW_EVERYONE_LIST_CONFIRMATION_MESSAGE")];

        return;
    }

    orig_listSectionController(self, _cmd, arg1, arg2);
}

%end

// Same two entry points as the Objective-C follow controller above, on the Swift class that
// replaced it. Demangled: IGFollowing.IGFollowController. Builds that still ship the
// Objective-C class do not define this one, so the group binds nothing there and vice versa.
%group MGFollowConfirmSwiftHooks

%hook _TtC11IGFollowing18IGFollowController

// Follow button tapped through a gesture recogniser
- (void)didPressFollowButtonWith:(id)arg1 {
    CONFIRMFOLLOWTAP(%orig);
}

// Follow button tapped as a plain control event
- (void)didPressFollowButtonFromControlEvent {
    CONFIRMFOLLOWTAP(%orig);
}

// Kept for the surfaces that still reach this from Objective-C. On builds where the caller is Swift
// too, the selection hook below is what catches the unfollow.
- (void)performUnfollow {
    MGConfirmUnfollow(^(void) {
        %orig;
    });
}

%end

%end

////////////////////////////////////////////////////////

// Row identifiers used by the relationship sheet, unchanged from IG 410 through 442:
// 0 close friends, 1 mute, 2 unfollow, 3 restrict, 5 favorites.
static const NSInteger kMGFollowSheetUnfollowRow = 2;

// The sheet keeps the rows it is showing in an array of boxed row identifiers, which is the only
// description of a row that is not a localized title. Newer builds renamed the backing store when
// the class moved to Swift, so both spellings are tried and the result is type checked before use.
static BOOL MGFollowSheetRowIsUnfollow(id sectionController, NSInteger index) {
    id rows = [MGUtils getIvarForObj:sectionController name:"rowValues"];
    if (![rows isKindOfClass:[NSArray class]])
        rows = [MGUtils getIvarForObj:sectionController name:"_rowValues"];

    if (![rows isKindOfClass:[NSArray class]] || index < 0 || (NSUInteger)index >= [rows count]) {
        MGLog(@"General", @"[MartyGram] Follow confirm: unreadable relationship sheet rows on %@",
               NSStringFromClass([sectionController class]));
        return NO;
    }

    id value = [rows objectAtIndex:(NSUInteger)index];
    return [value respondsToSelector:@selector(integerValue)] &&
           [value integerValue] == kMGFollowSheetUnfollowRow;
}

// The list adapter owning a section controller hands out selection changes, so the row is cleared
// through the same context Instagram uses rather than by reaching for the collection view.
static void MGDeselectSectionControllerRow(id sectionController, NSInteger index) {
    id context = MGObjectForKnownSelector(sectionController, @selector(collectionContext));
    SEL deselect = @selector(deselectItemAtIndex:sectionController:animated:);
    if (![context respondsToSelector:deselect])
        return;

    ((void (*)(id, SEL, NSInteger, id, BOOL))objc_msgSend)(context, deselect, index, sectionController, NO);
}

// The relationship sheet the profile follow button opens while already following. Selecting its
// Unfollow row runs the unfollow through the follow controller's own internals, which are out of
// reach once that class is Swift, so the selection itself is where the action is confirmed. The list
// adapter driving this callback is Objective-C, so it still dispatches normally.
%group MGFollowConfirmSheetHooks

// Demangled: IGProfileFollowing.IGProfileFollowActionsSectionController
%hook _TtC18IGProfileFollowing39IGProfileFollowActionsSectionController

- (void)didSelectItemAtIndex:(NSInteger)index {
    if (!MGFollowSheetRowIsUnfollow(self, index)) {
        return %orig;
    }

    MGConfirmUnfollowElseRestore(
        ^(void) {
            %orig;
        },
        ^(void) {
            // Clearing the selection is part of what Instagram's own handler does, so declining the
            // prompt has to do it instead or the row stays highlighted behind the dismissed alert.
            MGDeselectSectionControllerRow(self, index);
        });
}

%end

%end

static void MGInstallFollowAllConfirmHook(void) {
    Class cls = objc_getClass("IGDirectDetailMembersKit.IGDirectThreadDetailsMembersListViewController");
    if (!cls)
        return;

    MSHookMessageEx(
        cls,
        @selector(listSectionController:didTapHeaderButtonWithViewModel:),
        (IMP)hooked_listSectionController,
        (IMP *)&orig_listSectionController);
}

void MGInstallFollowConfirmHooksIfNeeded(void) {
    if (![MGUtils getBoolPref:@"profile_confirm_follow"] && ![MGUtils getBoolPref:@"profile_confirm_unfollow"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGFollowConfirmHooks);
        %init(MGFollowConfirmSwiftHooks);
        %init(MGFollowConfirmSheetHooks);
        MGInstallFollowAllConfirmHook();
    });
}
