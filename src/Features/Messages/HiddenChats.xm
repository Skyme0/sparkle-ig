#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "MGStrings.h"

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Messages/MGDirectHiddenChats.h"
#import "../../Shared/Messages/MGDirectHiddenChatsLockManager.h"
#import "../../Shared/Messages/MGDirectInboxMenu.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Utils.h"

// Chats the user has hidden are removed from the inbox list, and brought back for
// as long as the inbox title is held down.
//
// Everything here re-reads its preferences at call time, so the toggles take
// effect without a restart. Filtering is deliberately confined to the inbox's own
// list: search, thread creation and the requests inbox keep showing the thread, so
// a hidden chat is never unreachable and the user can always long-press it back.

static const void *kMGHiddenChatsGestureKey = &kMGHiddenChatsGestureKey;

// The inbox currently on screen, so a change to the hidden set can re-diff the list
// the user is looking at without walking the view controller tree. Weak: the inbox
// is owned by its navigation stack and is torn down on account switches.
static __weak UIViewController *MGHiddenChatsVisibleInbox;

// Unread threads currently being filtered out, refreshed on every inbox list pass.
// The badge subtracts this, so it can only be as fresh as the last inbox render:
// before the inbox has ever been built there is nothing to subtract and the badge
// is left exactly as Instagram computed it.
static NSUInteger MGHiddenChatsUnreadCount = 0;

// Bumped on every change to the hidden set or the reveal state, and compared
// against what the inbox last rendered. Unhiding from the settings list happens
// while the inbox is off screen, and Instagram does not necessarily re-diff a list
// it did not change, so the inbox reloads itself on its way back when it is behind.
static NSUInteger MGHiddenChatsGeneration = 0;
static NSUInteger MGHiddenChatsRenderedGeneration = 0;

#pragma mark - Inbox list filtering

static BOOL MGHiddenChatsViewModelIsThreadCell(id viewModel) {
    if (!viewModel)
        return NO;
    // Matched on the selector rather than the class: the thread cell view model is
    // one of the types Instagram has been migrating between ObjC and Swift, and its
    // class name is not stable across versions the way `threadId` is.
    return [viewModel respondsToSelector:@selector(threadId)];
}

static BOOL MGHiddenChatsViewModelIsUnread(id viewModel) {
    if ([viewModel respondsToSelector:@selector(isUnseen)] &&
        ((BOOL (*)(id, SEL))objc_msgSend)(viewModel, @selector(isUnseen)))
        return YES;
    if ([viewModel respondsToSelector:@selector(hasUnseenMessages)])
        return ((BOOL (*)(id, SEL))objc_msgSend)(viewModel, @selector(hasUnseenMessages));
    return NO;
}

/// Membership test on the inbox hot path, which runs once per thread on every list
/// diff. The cheap case -- the thread's own id -- is one selector call and a set
/// lookup; the participant fallback that survives a changed thread id costs a walk
/// of the view model, so it only runs when the id missed.
static BOOL MGHiddenChatsViewModelIsHidden(id viewModel) {
    NSString *threadId = nil;
    @try {
        threadId = ((NSString *(*)(id, SEL))objc_msgSend)(viewModel, @selector(threadId));
    } @catch (__unused NSException *exception) {
        threadId = nil;
    }
    if ([threadId isKindOfClass:[NSString class]] && MGDirectHiddenChatListContainsThreadId(threadId))
        return YES;

    MGDirectThreadContext *context = MGDirectThreadContextFromInboxViewModel(viewModel);
    if (context.threadId.length == 0)
        return NO;
    return MGDirectHiddenChatListContainsContext(context);
}

// Newest message timestamp on each side of the filter, and a counter so a waiting
// haptic can tell whether a fresh pass has run at all. Timestamps rather than unread
// counts: a second message into an already-unread chat leaves the count alone.
static NSTimeInterval MGHiddenChatsNewestHiddenActivity;
static NSTimeInterval MGHiddenChatsNewestVisibleActivity;
static NSUInteger MGHiddenChatsFilterPassCount;

static NSTimeInterval MGHiddenChatsViewModelActivity(id viewModel) {
    if (![viewModel respondsToSelector:@selector(mostRecentMessageActivityDate)])
        return 0;
    id date = ((id (*)(id, SEL))objc_msgSend)(viewModel, @selector(mostRecentMessageActivityDate));
    return [date isKindOfClass:[NSDate class]] ? ((NSDate *)date).timeIntervalSinceReferenceDate : 0;
}

static NSArray *MGHiddenChatsFilterInboxObjects(NSArray *objects) {
    if (![objects isKindOfClass:[NSArray class]] || objects.count == 0)
        return objects;
    if (!MGDirectHiddenChatsShouldFilterInbox()) {
        // Revealed (or nothing hidden): the badge must not keep subtracting a count
        // captured while the list was filtered.
        MGHiddenChatsUnreadCount = 0;
        MGHiddenChatsRenderedGeneration = MGHiddenChatsGeneration;
        return objects;
    }

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:objects.count];
    NSUInteger unread = 0;
    NSTimeInterval newestHidden = 0;
    NSTimeInterval newestVisible = 0;
    for (id object in objects) {
        if (!MGHiddenChatsViewModelIsThreadCell(object)) {
            [filtered addObject:object];
            continue;
        }
        if (!MGHiddenChatsViewModelIsHidden(object)) {
            newestVisible = MAX(newestVisible, MGHiddenChatsViewModelActivity(object));
            [filtered addObject:object];
            continue;
        }
        newestHidden = MAX(newestHidden, MGHiddenChatsViewModelActivity(object));
        if (MGHiddenChatsViewModelIsUnread(object))
            unread++;
    }

    MGHiddenChatsUnreadCount = unread;
    MGHiddenChatsRenderedGeneration = MGHiddenChatsGeneration;
    MGHiddenChatsNewestHiddenActivity = newestHidden;
    MGHiddenChatsNewestVisibleActivity = newestVisible;
    MGHiddenChatsFilterPassCount++;
    if (filtered.count != objects.count) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Filtered inbox objects total=%lu shown=%lu unreadHidden=%lu",
               (unsigned long)objects.count,
               (unsigned long)filtered.count,
               (unsigned long)unread);
    }
    return filtered.copy;
}

%group MGHiddenChatsInboxHooks

%hook IGDirectInboxListAdapterDataSource

- (id)objectsForListAdapter:(id)adapter {
    return MGHiddenChatsFilterInboxObjects(%orig);
}

%end

%end

#pragma mark - Reveal

static void MGHiddenChatsToggleReveal(void);
static void MGHiddenChatsToggleShareReveal(UIView *source);
static void MGHiddenChatsEndShareReveal(NSString *reason);
static BOOL MGHiddenChatsShareRevealCoversController(UIViewController *controller);
static void MGHiddenChatsScheduleShareRevealCheck(void);
static UIViewController *MGHiddenChatsRecipientListForView(UIView *view);
static BOOL MGHiddenChatsShareRevealAvailable(void);

@interface MGHiddenChatsRevealGestureTarget : NSObject <UIGestureRecognizerDelegate>
@end

@implementation MGHiddenChatsRevealGestureTarget

+ (instancetype)shared {
    static MGHiddenChatsRevealGestureTarget *shared;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        shared = [self new];
    });
    return shared;
}

/// Re-diffs a list Instagram owns so a change to the hidden set takes effect
/// immediately. Without this the list keeps whatever `objectsForListAdapter:` last
/// returned until Instagram happens to update it, so hiding a chat appears to do
/// nothing until the screen is left and re-entered. Used by the inbox and by the
/// share sheet's recipient list, which are two different classes around one adapter.
+ (void)mg_reloadListForViewController:(UIViewController *)controller {
    if (!controller)
        return;
    id adapter = nil;
    if ([controller respondsToSelector:@selector(listAdapter)])
        adapter = ((id (*)(id, SEL))objc_msgSend)(controller, @selector(listAdapter));
    if (!adapter)
        adapter = [MGUtils getIvarForObj:controller name:"_listAdapter"];
    if (!adapter)
        adapter = [MGUtils getIvarForObj:controller name:"listAdapter"];
    SEL performUpdates = @selector(performUpdatesAnimated:completion:);
    if (![adapter respondsToSelector:performUpdates]) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] List reload skipped: adapter=%@<%p> cannot perform updates",
               NSStringFromClass([adapter class]),
               adapter);
        return;
    }
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(adapter, performUpdates, YES, nil);
}

- (void)mg_handleTitleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan)
        return;
    MGHiddenChatsToggleReveal();
}

- (void)mg_handleShareRevealLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan)
        return;
    MGHiddenChatsToggleShareReveal(recognizer.view);
}

/// Set only on the share sheet recogniser. It recognises, and so cancels the button's
/// own tap, exactly when the long press is going to do something: inside a recipient
/// list, with the feature on and something to show. Everywhere else it never begins,
/// and the facepile button keeps opening the group composer on a held finger the way
/// Instagram intends.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    return MGHiddenChatsShareRevealAvailable() && MGHiddenChatsRecipientListForView(recognizer.view) != nil;
}

@end

/// Flips the reveal and reports what happened. The list itself is re-diffed by the
/// change observer, which also covers a reveal ending on its own.
static void MGHiddenChatsToggleReveal(void) {
    if (!MGDirectHiddenChatsEnabled())
        return;
    if (MGDirectHiddenChatCount() == 0 && !MGDirectHiddenChatsRevealed()) {
        // Nothing to reveal. Saying so beats a gesture that silently does nothing,
        // since the user cannot see the list they are asking for either way.
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_NONE_HIDDEN_TITLE"),
                  MGL(@"MESSAGES_HIDDEN_CHATS_NONE_HIDDEN_SUBTITLE"),
                  @"eye_off",
                  MGNotificationToneInfo);
        return;
    }

    if (MGDirectHiddenChatsRevealed()) {
        MGDirectSetHiddenChatsRevealed(NO);
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_CONCEALED_TITLE"),
                  nil,
                  @"eye_off",
                  MGNotificationToneInfo);
        return;
    }

    // Authentication guards the reveal only, never the concealing above: locking the
    // list back up must always be possible, including when biometrics just failed.
    MGDirectHiddenChatsAuthenticate(MGHiddenChatsVisibleInbox, ^(BOOL granted) {
        if (!granted)
            return;
        MGDirectSetHiddenChatsRevealed(YES);
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_REVEALED_TITLE"),
                  nil,
                  @"eye",
                  MGNotificationToneInfo);
    });
}

#pragma mark - Reveal gesture: Instagram's own title long press

// The inbox header already recognises a long press on its title and forwards it to
// its delegate, so the reveal rides on that recogniser instead of adding a second
// one to the same label, where the two would compete for the touch. The callback is
// underscore prefixed on older builds and unprefixed on the Swift header view.
static void (*MGHiddenChatsOrigTitleLongPress)(id, SEL, id);

static void MGHiddenChatsTitleLongPress(id self, SEL _cmd, id recognizer) {
    MGHiddenChatsOrigTitleLongPress(self, _cmd, recognizer);
    if ([recognizer isKindOfClass:[UIGestureRecognizer class]] &&
        ((UIGestureRecognizer *)recognizer).state != UIGestureRecognizerStateBegan)
        return;
    MGHiddenChatsToggleReveal();
}

static BOOL MGHiddenChatsInstallTitleLongPressHook(void) {
    Class headerClass = MGResolveIGClass(@"IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView",
                                          @"IGDirectInboxNavigationHeaderView");
    if (!headerClass)
        return NO;

    for (NSString *name in @[ @"titleLabelLongPressed:", @"_titleLabelLongPressed:" ]) {
        SEL selector = NSSelectorFromString(name);
        if (!class_getInstanceMethod(headerClass, selector))
            continue;
        MSHookMessageEx(headerClass, selector, (IMP)MGHiddenChatsTitleLongPress, (IMP *)&MGHiddenChatsOrigTitleLongPress);
        MGLog(@"Messages", @"[MartyGram HiddenChats] Reveal riding on the header title long press class=%@ selector=%@",
               NSStringFromClass(headerClass),
               name);
        return YES;
    }
    return NO;
}

#pragma mark - Reveal gesture: fallback recogniser

/// The title label the fallback gesture attaches to. Instance variables are
/// underscore prefixed on the older view controller and unprefixed on the Swift one,
/// and the title is drawn either as a plain label or inside a navigation header, so
/// each spelling is tried before giving up.
static UIView *MGHiddenChatsTitleView(UIViewController *inbox) {
    for (NSString *name in @[ @"_titleLabelView", @"titleLabelView" ]) {
        UIView *label = [MGUtils getIvarForObj:inbox name:name.UTF8String];
        if ([label isKindOfClass:[UILabel class]])
            return label;
    }

    for (NSString *name in @[ @"_navigationHeaderView", @"navigationHeaderView" ]) {
        UIView *header = [MGUtils getIvarForObj:inbox name:name.UTF8String];
        if (![header isKindOfClass:[UIView class]])
            continue;
        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:header];
        // Breadth-first and shallow on purpose: the title sits near the top of the
        // header, and a deep walk on every appearance is exactly the kind of tree
        // traversal that shows up as navigation lag.
        for (NSUInteger depth = 0; depth < 3 && queue.count > 0; depth++) {
            NSMutableArray<UIView *> *next = [NSMutableArray array];
            for (UIView *view in queue) {
                if ([view isKindOfClass:[UILabel class]] && ((UILabel *)view).text.length > 0)
                    return view;
                [next addObjectsFromArray:view.subviews];
            }
            queue = next;
        }
    }

    UIView *titleView = inbox.navigationItem.titleView;
    return [titleView isKindOfClass:[UIView class]] ? titleView : nil;
}

static void MGHiddenChatsInstallRevealGesture(UIViewController *inbox) {
    if (!MGDirectHiddenChatsEnabled())
        return;
    if (objc_getAssociatedObject(inbox, kMGHiddenChatsGestureKey))
        return;

    UIView *titleView = MGHiddenChatsTitleView(inbox);
    if (!titleView) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Reveal gesture not installed: no inbox title view");
        return;
    }

    titleView.userInteractionEnabled = YES;
    UILongPressGestureRecognizer *recognizer =
        [[UILongPressGestureRecognizer alloc] initWithTarget:[MGHiddenChatsRevealGestureTarget shared]
                                                      action:@selector(mg_handleTitleLongPress:)];
    // Instagram puts its own gestures on the header (the account switcher among
    // them); ours must not cancel them when it does nothing.
    recognizer.cancelsTouchesInView = NO;
    [titleView addGestureRecognizer:recognizer];
    objc_setAssociatedObject(inbox, kMGHiddenChatsGestureKey, recognizer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGLog(@"Messages", @"[MartyGram HiddenChats] Installed fallback reveal gesture on %@<%p>",
           NSStringFromClass([titleView class]),
           titleView);
}

#pragma mark - Inbox lifecycle

// NO while the reveal rides on Instagram's own title long press, which is the normal
// case; the fallback recogniser is only added when that callback is missing.
static BOOL MGHiddenChatsNeedsFallbackGesture = NO;

static void MGHiddenChatsNoteInboxAppeared(UIViewController *inbox) {
    MGHiddenChatsVisibleInbox = inbox;
    if (MGHiddenChatsNeedsFallbackGesture)
        MGHiddenChatsInstallRevealGesture(inbox);
    if (MGDirectHiddenChatsEnabled() && MGHiddenChatsRenderedGeneration != MGHiddenChatsGeneration)
        [MGHiddenChatsRevealGestureTarget mg_reloadListForViewController:inbox];
}

/// Opening a chat from a revealed list must not end the reveal, or coming back from
/// a hidden chat would find it gone. A pushed thread leaves the inbox on its own
/// navigation stack with something above it; every other way of leaving (switching
/// tabs, popping the inbox) leaves the inbox itself on top or off the stack.
static void MGHiddenChatsNoteInboxDisappeared(UIViewController *inbox) {
    if (MGHiddenChatsVisibleInbox == inbox)
        MGHiddenChatsVisibleInbox = nil;
    UINavigationController *navigation = inbox.navigationController;
    if (navigation && navigation.topViewController != inbox && [navigation.viewControllers containsObject:inbox])
        return;
    MGDirectHiddenChatsNoteLeftInbox();
}

%group MGHiddenChatsRevealHooks

%hook IGDirectInboxViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteInboxAppeared(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteInboxDisappeared(self);
}

%end

%end

// The Swift inbox view controller that replaced the ObjC one on newer builds is a
// separate class, not a subclass, so it needs the same two hooks. Which one backs
// the inbox is a server decision, so both are installed and whichever runs wins.
%group MGHiddenChatsRevealSwiftHooks

%hook IGDirectInboxSwiftViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteInboxAppeared(self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteInboxDisappeared(self);
}

%end

%end

#pragma mark - Notification suppression

/// YES when a notification payload names a hidden thread.
///
/// Instagram's DM payload shape changes between versions and between transports
/// (the realtime copy and the push copy carry different key sets), so rather than
/// depending on one key this looks for a hidden thread id anywhere in the payload.
/// Thread ids are long and effectively unique, so a value match is not ambiguous.
static BOOL MGHiddenChatsPayloadNamesHiddenThread(id value, NSUInteger depth) {
    if (depth > 3 || !value)
        return NO;

    if ([value isKindOfClass:[NSString class]]) {
        NSString *string = (NSString *)value;
        if (string.length < 8)
            return NO;
        for (NSDictionary *entry in MGDirectHiddenChatList()) {
            NSString *threadId = [entry[@"threadId"] isKindOfClass:[NSString class]] ? entry[@"threadId"] : nil;
            if (threadId.length >= 8 && [string rangeOfString:threadId].location != NSNotFound)
                return YES;
        }
        return NO;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        for (id nested in ((NSDictionary *)value).allValues) {
            if (MGHiddenChatsPayloadNamesHiddenThread(nested, depth + 1))
                return YES;
        }
        return NO;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        for (id nested in (NSArray *)value) {
            if (MGHiddenChatsPayloadNamesHiddenThread(nested, depth + 1))
                return YES;
        }
    }
    return NO;
}

static BOOL MGHiddenChatsShouldSuppressNotification(UNNotificationRequest *request) {
    if (!MGDirectHiddenChatsEnabled() || ![MGUtils getBoolPref:@"msgs_hidden_chats_mute_notifications"])
        return NO;
    if (MGDirectHiddenChatCount() == 0)
        return NO;
    return MGHiddenChatsPayloadNamesHiddenThread(request.content.userInfo, 0);
}

%group MGHiddenChatsNotificationHooks

%hook UNUserNotificationCenter

- (void)addNotificationRequest:(UNNotificationRequest *)request withCompletionHandler:(void (^)(NSError *error))completionHandler {
    // Installed from the surface registry, which already honours the master kill
    // switch, but this also runs off the main thread on a push, so the pref read is
    // kept as the only work done before falling through.
    if (!MGHiddenChatsShouldSuppressNotification(request)) {
        %orig;
        return;
    }

    MGLog(@"Messages", @"[MartyGram HiddenChats] Suppressed notification for hidden chat identifier=%@", request.identifier ?: @"(none)");
    // Drop it, but satisfy the API contract by completing without an error.
    if (completionHandler)
        completionHandler(nil);
}

%end

%end

#pragma mark - Badge exclusion

static unsigned long long MGHiddenChatsAdjustedCount(unsigned long long count) {
    if (!MGDirectHiddenChatsEnabled() || ![MGUtils getBoolPref:@"msgs_hidden_chats_exclude_badge"])
        return count;
    if (MGHiddenChatsUnreadCount == 0 || MGDirectHiddenChatsRevealed())
        return count;
    return count > MGHiddenChatsUnreadCount ? count - MGHiddenChatsUnreadCount : 0;
}

%group MGHiddenChatsBadgeHooks

%hook IGBadgeData

- (unsigned long long)directMessagesServerCalculated {
    return MGHiddenChatsAdjustedCount(%orig);
}

- (NSNumber *)directMessagesClientCalculated {
    NSNumber *original = %orig;
    if (![original isKindOfClass:[NSNumber class]])
        return original;
    unsigned long long adjusted = MGHiddenChatsAdjustedCount(original.unsignedLongLongValue);
    return adjusted == original.unsignedLongLongValue ? original : @(adjusted);
}

%end

%end

#pragma mark - Share sheet recipients

// The share sheet opens on the people Instagram ranks you as messaging most, which is
// the one other place a hidden chat announces itself without being asked for. It is
// filtered on the same terms as the inbox, and like the inbox only in its resting
// state: as soon as there is a search query the full list is handed back, so a hidden
// chat is still reachable by name and nothing becomes un-shareable.
// Revealing inside the share sheet is deliberately its own state rather than the
// inbox reveal: sharing to a hidden chat is a one-off errand, and borrowing the inbox
// reveal for it would leave the inbox itself unhidden afterwards. It is never
// persisted and is dropped when the sheet goes away, so every sheet opens hidden.
static BOOL MGHiddenChatsShareRevealed = NO;

/// A reveal that ends has to re-arm the lock, or the unlock it was granted would make
/// every later reveal free for as long as the app stayed alive. The inbox reveal does
/// this from its own state setter; while that reveal is still up it owns the lock and
/// will re-arm it when it ends, so this only acts when the share sheet was the last
/// thing holding it open.
static void MGHiddenChatsRearmLock(void) {
    if (MGDirectHiddenChatsRevealed())
        return;
    [[MGDirectHiddenChatsLockManager sharedManager] lockContent];
}

// The recipient list on screen, so the long press can re-diff the list it belongs to
// without walking the view controller tree.
static __weak UIViewController *MGHiddenChatsVisibleRecipientList;

// Every recipient list currently on screen, weakly held.
static NSHashTable<UIViewController *> *MGHiddenChatsVisibleRecipientLists(void) {
    static NSHashTable *lists;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lists = [NSHashTable weakObjectsHashTable];
    });
    return lists;
}

// The recipient lists taking part in the current reveal, weakly held. Appearance
// callbacks turned out to be the wrong signal for when a reveal is over: tapping the
// search field hands the sheet to a full screen list whose appearance is reported
// late enough that the sheet looks closed in between. Object lifetime is the honest
// signal instead. While any list that has drawn revealed chats is still alive, the
// sheet is still up; when the sheet closes they all deallocate together.
static NSHashTable<UIViewController *> *MGHiddenChatsRevealParticipants(void) {
    static NSHashTable *participants;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        participants = [NSHashTable weakObjectsHashTable];
    });
    return participants;
}

/// Re-read at call time like every other MartyGram preference, so the toggle takes
/// effect on the next sheet without a restart.
static BOOL MGHiddenChatsShareSheetFilterEnabled(void) {
    return MGDirectHiddenChatsEnabled() && [MGUtils getBoolPref:@"msgs_hidden_chats_hide_in_share_sheet"];
}

static BOOL MGHiddenChatsIsRecipientListController(UIViewController *controller) {
    if (!controller)
        return NO;
    for (NSString *name in @[ @"IGDirectRecipientListViewController",
                              @"IGDirectRecipientPickerViewController",
                              @"IGDirectThreadCreationViewController" ]) {
        Class controllerClass = NSClassFromString(name);
        if (controllerClass && [controller isKindOfClass:controllerClass])
            return YES;
    }
    return NO;
}

/// The recipient list a view belongs to. The search bar can be owned by a child view
/// controller, so the nearest one is only the starting point.
static UIViewController *MGHiddenChatsRecipientListForView(UIView *view) {
    UIViewController *controller = [MGUtils nearestViewControllerForView:view];
    for (NSUInteger depth = 0; controller && depth < 4; depth++, controller = controller.parentViewController) {
        if (MGHiddenChatsIsRecipientListController(controller))
            return controller;
    }
    return nil;
}

static BOOL MGHiddenChatsRecipientIsHidden(id recipient) {
    if (![recipient respondsToSelector:@selector(threadID)])
        return NO;
    NSString *threadId = ((NSString *(*)(id, SEL))objc_msgSend)(recipient, @selector(threadID));
    if ([threadId isKindOfClass:[NSString class]] && MGDirectHiddenChatListContainsThreadId(threadId))
        return YES;

    // Participant fallback, for the same reason the inbox has one: a suggested
    // recipient can carry no thread id at all, and an existing thread's id changes
    // when a request is accepted or a group is re-created.
    if (![recipient respondsToSelector:@selector(users)])
        return NO;
    NSArray *users = ((NSArray *(*)(id, SEL))objc_msgSend)(recipient, @selector(users));
    if (![users isKindOfClass:[NSArray class]] || users.count == 0)
        return NO;
    NSMutableArray<NSString *> *pks = [NSMutableArray arrayWithCapacity:users.count];
    for (id user in users) {
        NSString *pk = [MGUtils pkFromIGUser:user];
        if (pk.length > 0)
            [pks addObject:pk];
    }
    if (pks.count == 0)
        return NO;
    BOOL isGroup = [recipient respondsToSelector:@selector(isGroupThread)] &&
                   ((BOOL (*)(id, SEL))objc_msgSend)(recipient, @selector(isGroupThread));
    return MGDirectHiddenChatListContainsParticipants(pks, isGroup);
}

/// The picker's own search field. Read from the ivar rather than tracked through the
/// delegate callbacks, so a list rebuilt for any other reason still sees the query
/// that is on screen.
static const void *kMGHiddenChatsSearchQueryKey = &kMGHiddenChatsSearchQueryKey;

/// Instagram's own search delegate callback is the only reliable query source here:
/// the full screen search list draws its field from a container, so the controller's
/// own search bar reads empty while results are narrowing on every keystroke.
static void MGHiddenChatsNoteSearchQuery(id controller, id text) {
    NSString *query = [text isKindOfClass:[NSString class]] ? text : nil;
    objc_setAssociatedObject(controller, kMGHiddenChatsSearchQueryKey, query.length > 0 ? query : nil,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
}

static NSString *MGHiddenChatsRecipientSearchText(id controller) {
    NSString *recorded = objc_getAssociatedObject(controller, kMGHiddenChatsSearchQueryKey);
    if (recorded.length > 0)
        return recorded;
    id searchBar = [MGUtils getIvarForObj:controller name:"_searchBar"];
    if ([searchBar respondsToSelector:@selector(text)]) {
        id text = ((id (*)(id, SEL))objc_msgSend)(searchBar, @selector(text));
        if ([text isKindOfClass:[NSString class]])
            return text;
    }
    // The new message composer types into a token field rather than a search bar and
    // keeps the live query here.
    id query = [MGUtils getIvarForObj:controller name:"_currSearchQuery"];
    return [query isKindOfClass:[NSString class]] ? query : nil;
}

static NSArray *MGHiddenChatsFilterRecipientObjects(id controller, NSArray *objects) {
    if (![objects isKindOfClass:[NSArray class]] || objects.count == 0)
        return objects;
    if (MGHiddenChatsShareRevealed) {
        if (![controller isKindOfClass:[UIViewController class]] ||
            MGHiddenChatsShareRevealCoversController(controller)) {
            // Whichever list is drawing the revealed chats keeps the reveal alive, so a
            // hand off into search carries it even though the first list is off screen.
            if ([controller isKindOfClass:[UIViewController class]])
                [MGHiddenChatsRevealParticipants() addObject:controller];
            return objects;
        }
        // A different sheet is asking, so this reveal was for a share that is over.
        // Ended here rather than on the timer, so the new sheet is never drawn revealed.
        MGHiddenChatsEndShareReveal(@"another sheet opened");
    }
    if (!MGHiddenChatsShareSheetFilterEnabled() || !MGDirectHiddenChatsShouldFilterInbox())
        return objects;
    if (MGHiddenChatsRecipientSearchText(controller).length > 0)
        return objects;

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:objects.count];
    for (id object in objects) {
        id recipient = nil;
        if ([object respondsToSelector:@selector(recipient)])
            recipient = ((id (*)(id, SEL))objc_msgSend)(object, @selector(recipient));
        if (recipient && MGHiddenChatsRecipientIsHidden(recipient))
            continue;
        [filtered addObject:object];
    }
    if (filtered.count != objects.count) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Filtered recipients on %@ total=%lu shown=%lu query=%lu",
               NSStringFromClass([controller class]),
               (unsigned long)objects.count,
               (unsigned long)filtered.count,
               (unsigned long)MGHiddenChatsRecipientSearchText(controller).length);
    }
    return filtered.copy;
}

// The modal the reveal belongs to. Instagram keeps its recipient list controllers
// alive after a sheet is dismissed, so object lifetime says nothing about whether the
// sheet is still up and a reveal leaked into every later share. The presentation does
// say it: a dismissed controller loses its presentingViewController, and a later sheet
// is a different presentation entirely.
static __weak UIViewController *MGHiddenChatsShareRevealPresentation;
static BOOL MGHiddenChatsShareRevealScoped = NO;

/// The presented modal a controller sits inside, or nil when it is not in one.
static UIViewController *MGHiddenChatsPresentationForController(UIViewController *controller) {
    UIViewController *outermost = controller;
    for (NSUInteger depth = 0; depth < 8 && outermost.parentViewController; depth++)
        outermost = outermost.parentViewController;
    return outermost.presentingViewController ? outermost : nil;
}

/// YES while `controller` is inside the modal the reveal was granted in, or inside
/// something presented on top of it. Entering search puts a full screen list above the
/// sheet, which is still the same share; a second sheet is not.
static BOOL MGHiddenChatsShareRevealCoversController(UIViewController *controller) {
    if (!MGHiddenChatsShareRevealScoped)
        return YES;
    UIViewController *presentation = MGHiddenChatsShareRevealPresentation;
    if (!presentation || !presentation.presentingViewController)
        return NO;
    UIViewController *node = MGHiddenChatsPresentationForController(controller);
    // Walked upwards through presenters only. Descending through presentedViewController
    // instead would revisit the same branches and is a known way to hang the app.
    for (NSUInteger depth = 0; depth < 8 && node; depth++) {
        if (node == presentation)
            return YES;
        node = MGHiddenChatsPresentationForController(node.presentingViewController);
    }
    return NO;
}

/// Whether a share sheet long press has anything to do. Also the gate on cancelling
/// the button's tap, so a sheet with nothing hidden behaves exactly like stock.
static BOOL MGHiddenChatsShareRevealAvailable(void) {
    if (!MGHiddenChatsShareSheetFilterEnabled())
        return NO;
    return MGHiddenChatsShareRevealed || MGDirectHiddenChatCount() > 0;
}

static void MGHiddenChatsToggleShareReveal(UIView *source) {
    UIViewController *host = MGHiddenChatsRecipientListForView(source) ?: MGHiddenChatsVisibleRecipientList;
    if (!host) {
        // The same button also sits in the inbox search bar, where the reveal belongs
        // to the title long press. Doing nothing there is intentional.
        MGLog(@"Messages", @"[MartyGram HiddenChats] Share reveal long press outside a recipient list, ignored");
        return;
    }
    if (!MGHiddenChatsShareSheetFilterEnabled())
        return;
    if (MGDirectHiddenChatCount() == 0 && !MGHiddenChatsShareRevealed) {
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_NONE_HIDDEN_TITLE"),
                  MGL(@"MESSAGES_HIDDEN_CHATS_NONE_HIDDEN_SUBTITLE"),
                  @"eye_off",
                  MGNotificationToneInfo);
        return;
    }

    if (MGHiddenChatsShareRevealed) {
        MGHiddenChatsEndShareReveal(@"toggled off");
        [MGHiddenChatsRevealGestureTarget mg_reloadListForViewController:host];
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_CONCEALED_TITLE"),
                  nil,
                  @"eye_off",
                  MGNotificationToneInfo);
        return;
    }

    MGDirectHiddenChatsAuthenticate(host, ^(BOOL granted) {
        if (!granted)
            return;
        MGHiddenChatsShareRevealed = YES;
        MGHiddenChatsShareRevealPresentation = MGHiddenChatsPresentationForController(host);
        MGHiddenChatsShareRevealScoped = MGHiddenChatsShareRevealPresentation != nil;
        [MGHiddenChatsRevealParticipants() addObject:host];
        MGHiddenChatsScheduleShareRevealCheck();
        MGLog(@"Messages", @"[MartyGram HiddenChats] Share sheet reveal scoped to %@",
               MGHiddenChatsShareRevealScoped ? NSStringFromClass([MGHiddenChatsShareRevealPresentation class])
                                               : @"(no modal, list lifetime)");
        [MGHiddenChatsRevealGestureTarget mg_reloadListForViewController:host];
        MGNotify(kMGNotificationDirectHiddenChat,
                  MGL(@"MESSAGES_HIDDEN_CHATS_REVEALED_TITLE"),
                  MGL(@"MESSAGES_HIDDEN_CHATS_SHARE_REVEAL_SUBTITLE"),
                  @"eye",
                  MGNotificationToneInfo);
    });
}

static const NSTimeInterval kMGHiddenChatsShareRevealGrace = 1.5;

static void MGHiddenChatsNoteRecipientListAppeared(UIViewController *controller) {
    MGHiddenChatsVisibleRecipientList = controller;
    [MGHiddenChatsVisibleRecipientLists() addObject:controller];
}

/// A closed sheet drops the reveal, so the next share starts hidden again. Checked one
/// runloop later rather than here: entering search replaces one recipient list with
/// another, and the outgoing list's disappearance can be reported either side of the
/// incoming list's appearance. Only when nothing is left has the sheet really gone.
static void MGHiddenChatsEndShareReveal(NSString *reason) {
    if (!MGHiddenChatsShareRevealed)
        return;
    MGHiddenChatsShareRevealed = NO;
    MGHiddenChatsShareRevealPresentation = nil;
    MGHiddenChatsShareRevealScoped = NO;
    [MGHiddenChatsRevealParticipants() removeAllObjects];
    MGHiddenChatsRearmLock();
    MGLog(@"Messages", @"[MartyGram HiddenChats] Share sheet reveal ended (%@)", reason);
}

/// Polls for the sheet having gone. Runs only while a reveal is up, which is rare and
/// short, and stops itself the moment the reveal ends.
static void MGHiddenChatsScheduleShareRevealCheck(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGHiddenChatsShareRevealGrace * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!MGHiddenChatsShareRevealed)
            return;
        if (MGHiddenChatsShareRevealScoped) {
            UIViewController *presentation = MGHiddenChatsShareRevealPresentation;
            if (presentation && presentation.presentingViewController) {
                MGHiddenChatsScheduleShareRevealCheck();
                return;
            }
            MGHiddenChatsEndShareReveal(@"sheet dismissed");
            return;
        }
        if (MGHiddenChatsRevealParticipants().count > 0) {
            MGHiddenChatsScheduleShareRevealCheck();
            return;
        }
        MGHiddenChatsEndShareReveal(@"sheet closed");
    });
}

static void MGHiddenChatsNoteRecipientListDisappeared(UIViewController *controller) {
    if (MGHiddenChatsVisibleRecipientList == controller)
        MGHiddenChatsVisibleRecipientList = nil;
    [MGHiddenChatsVisibleRecipientLists() removeObject:controller];
}

static const void *kMGHiddenChatsShareGestureKey = &kMGHiddenChatsShareGestureKey;

/// The facepile button in the recipient search bar is the one control that is always
/// there, never scrolls away and carries no long press of its own, so the reveal can
/// ride on it without competing for a touch.
static void MGHiddenChatsInstallShareRevealGesture(UIView *button) {
    if (!button || !MGDirectHiddenChatsEnabled())
        return;
    // The recogniser is attached whatever the share sheet preference says and asks
    // again in its delegate, so turning the preference on mid-session does not leave
    // the buttons already on screen without a gesture.
    if (objc_getAssociatedObject(button, kMGHiddenChatsShareGestureKey))
        return;

    UILongPressGestureRecognizer *recognizer =
        [[UILongPressGestureRecognizer alloc] initWithTarget:[MGHiddenChatsRevealGestureTarget shared]
                                                      action:@selector(mg_handleShareRevealLongPress:)];
    // Lifting the finger after a recognised long press would otherwise still send the
    // button its tap and open the group composer on top of the reveal. Cancelling the
    // touch only happens once the press is recognised, and the delegate below keeps it
    // from being recognised at all where the reveal does nothing, so an ordinary tap
    // and a held finger on any other screen are both untouched.
    recognizer.cancelsTouchesInView = YES;
    recognizer.delegate = [MGHiddenChatsRevealGestureTarget shared];
    [button addGestureRecognizer:recognizer];
    objc_setAssociatedObject(button, kMGHiddenChatsShareGestureKey, recognizer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

%group MGHiddenChatsShareRevealGestureHooks

%hook IGSearchBarNewGroupFacepileButton

- (void)layoutSubviews {
    %orig;
    MGHiddenChatsInstallShareRevealGesture((UIView *)self);
}

%end

%end

/// Direct's own search screen shows a recents list before anything is typed, built
/// from the same recipient models. That list is offered unasked, so it is filtered
/// like the share sheet; results for a typed query are not, so a hidden chat stays
/// findable by name.
static NSArray *MGHiddenChatsFilterInboxSearchObjects(id dataSource, NSArray *objects) {
    if (![objects isKindOfClass:[NSArray class]] || objects.count == 0)
        return objects;
    if (MGHiddenChatsShareRevealed || !MGHiddenChatsShareSheetFilterEnabled() || !MGDirectHiddenChatsShouldFilterInbox())
        return objects;
    if ([dataSource respondsToSelector:@selector(queryString)]) {
        NSString *query = ((NSString *(*)(id, SEL))objc_msgSend)(dataSource, @selector(queryString));
        if ([query isKindOfClass:[NSString class]] && query.length > 0)
            return objects;
    }

    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:objects.count];
    for (id object in objects) {
        id recipient = nil;
        if ([object respondsToSelector:@selector(recipient)])
            recipient = ((id (*)(id, SEL))objc_msgSend)(object, @selector(recipient));
        if (recipient && MGHiddenChatsRecipientIsHidden(recipient))
            continue;
        [filtered addObject:object];
    }
    if (filtered.count != objects.count) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Filtered inbox search recents total=%lu shown=%lu",
               (unsigned long)objects.count,
               (unsigned long)filtered.count);
    }
    return filtered.copy;
}

%group MGHiddenChatsInboxSearchHooks

%hook IGDirectInboxSearchListAdapterDataSource

- (id)objectsForListAdapter:(id)adapter {
    return MGHiddenChatsFilterInboxSearchObjects(self, %orig);
}

%end

%end

%group MGHiddenChatsShareSheetHooks

%hook IGDirectRecipientListViewController

- (id)objectsForListAdapter:(id)adapter {
    return MGHiddenChatsFilterRecipientObjects(self, %orig);
}

- (void)searchBar:(id)searchBar didChangeSearchText:(id)text {
    %orig;
    MGHiddenChatsNoteSearchQuery(self, text);
}

- (void)_searchCancelTapped {
    %orig;
    MGHiddenChatsNoteSearchQuery(self, nil);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListAppeared((UIViewController *)self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListDisappeared((UIViewController *)self);
}

%end

%end

%group MGHiddenChatsThreadCreationHooks

%hook IGDirectThreadCreationViewController

- (id)objectsForListAdapter:(id)adapter {
    return MGHiddenChatsFilterRecipientObjects(self, %orig);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListAppeared((UIViewController *)self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListDisappeared((UIViewController *)self);
}

%end

%end

%group MGHiddenChatsRecipientPickerHooks

%hook IGDirectRecipientPickerViewController

- (id)objectsForListAdapter:(id)adapter {
    return MGHiddenChatsFilterRecipientObjects(self, %orig);
}

- (void)searchBar:(id)searchBar didChangeSearchText:(id)text {
    %orig;
    MGHiddenChatsNoteSearchQuery(self, text);
}

- (void)_searchCancelTapped {
    %orig;
    MGHiddenChatsNoteSearchQuery(self, nil);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListAppeared((UIViewController *)self);
}

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    MGHiddenChatsNoteRecipientListDisappeared((UIViewController *)self);
}

%end

%end

#pragma mark - Inbox haptic

// Instagram plays a local haptic when a message lands while the inbox is on screen.
// That is not the push, so muting the thread on the account does not touch it, and a
// hidden chat still buzzes the device it is hidden on.
//
// The only method reachable from Objective-C is the helper's generate:, which is handed
// a feedback style and nothing about the thread, and it runs about 15ms BEFORE the list
// diff that would say which thread moved. So the haptic is held rather than dropped:
// once the diff lands, the newest message timestamp on each side of the filter says
// whether the message belongs to a hidden chat, and the haptic is either played late or
// abandoned. Anything ambiguous plays, because a missing buzz is worse than a late one.
static const NSTimeInterval kMGHiddenChatsHapticDecisionDelay = 0.15;
static void (*MGHiddenChatsOrigGenerateHaptic)(id, SEL, unsigned long long);

static BOOL MGHiddenChatsShouldFilterHaptics(void) {
    return MGDirectHiddenChatsEnabled() && [MGUtils getBoolPref:@"msgs_hidden_chats_mute_notifications"] &&
           !MGDirectHiddenChatsRevealed() && MGDirectHiddenChatCount() > 0;
}

static void MGHiddenChatsGenerateHaptic(id self, SEL _cmd, unsigned long long style) {
    if (!MGHiddenChatsShouldFilterHaptics()) {
        MGHiddenChatsOrigGenerateHaptic(self, _cmd, style);
        return;
    }

    NSTimeInterval hiddenBefore = MGHiddenChatsNewestHiddenActivity;
    NSTimeInterval visibleBefore = MGHiddenChatsNewestVisibleActivity;
    NSUInteger passBefore = MGHiddenChatsFilterPassCount;
    __strong id helper = self;

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGHiddenChatsHapticDecisionDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       BOOL diffed = MGHiddenChatsFilterPassCount != passBefore;
                       BOOL hiddenAdvanced = MGHiddenChatsNewestHiddenActivity > hiddenBefore;
                       BOOL visibleAdvanced = MGHiddenChatsNewestVisibleActivity > visibleBefore;
                       // Both sides moving means two messages landed together and one of
                       // them is a chat the user can see, so it keeps its haptic.
                       if (diffed && hiddenAdvanced && !visibleAdvanced) {
                           MGLog(@"Messages", @"[MartyGram HiddenChats] Suppressed inbox haptic for a hidden chat style=%llu", style);
                           return;
                       }
                       // Logged too: only the suppression being visible makes a wrongly
                       // swallowed haptic indistinguishable from one that never fired.
                       MGLog(@"Messages", @"[MartyGram HiddenChats] Played inbox haptic style=%llu diffed=%d hidden=%d visible=%d",
                              style, diffed, hiddenAdvanced, visibleAdvanced);
                       MGHiddenChatsOrigGenerateHaptic(helper, _cmd, style);
                   });
}

static void MGHiddenChatsInstallHapticHook(void) {
    Class helper = MGResolveIGClass(@"IGDirectInAppNotificationService.IGDirectInboxHapticFeedbackHelper",
                                     @"IGDirectInboxHapticFeedbackHelper");
    SEL selector = NSSelectorFromString(@"generate:");
    if (!helper || !class_getInstanceMethod(helper, selector)) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Inbox haptic helper unavailable class=%@",
               helper ? NSStringFromClass(helper) : @"(none)");
        return;
    }
    MSHookMessageEx(helper, selector, (IMP)MGHiddenChatsGenerateHaptic, (IMP *)&MGHiddenChatsOrigGenerateHaptic);
    MGLog(@"Messages", @"[MartyGram HiddenChats] Inbox haptic hook installed on %@", NSStringFromClass(helper));
}

#pragma mark - Installation

extern "C" void MGInstallHiddenChatsHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGDirectInboxMenuRegisterProvider(@"hidden_chats", 0, ^NSArray<UIMenuElement *> *(MGDirectThreadContext *context, id viewModel) {
            (void)viewModel;
            if (!MGDirectHiddenChatsEnabled())
                return nil;
            NSString *title = MGDirectHiddenChatsMenuActionTitle(context);
            if (title.length == 0)
                return nil;

            BOOL hidden = MGDirectHiddenChatListContainsContext(context);
            // Not the eye pair: the seen toggle directly below in the same section
            // owns that, and two eyes in one menu read as two views of one setting.
            UIAction *action = [UIAction actionWithTitle:title
                                                   image:[MGAssetUtils menuIconNamed:hidden ? @"messages" : @"messages_off"
                                                                            pointSize:kMGInstagramMenuIconPointSize]
                                              identifier:nil
                                                 handler:^(__unused UIAction *menuAction) {
                                                     MGDirectHiddenChatsToggleThread(context, nil);
                                                 }];
            return @[ action ];
        });
        MGDirectInboxMenuInstallHooksIfNeeded();
        MGHiddenChatsInstallHapticHook();
        MGHiddenChatsNeedsFallbackGesture = !MGHiddenChatsInstallTitleLongPressHook();
        if (MGHiddenChatsNeedsFallbackGesture)
            MGLog(@"Messages", @"[MartyGram HiddenChats] Inbox header title long press unavailable, falling back to an added recogniser");

        %init(MGHiddenChatsInboxHooks,
              IGDirectInboxListAdapterDataSource = MGResolveIGClass(@"IGDirectInboxListAdapterDataSource.IGDirectInboxListAdapterDataSource", @"IGDirectInboxListAdapterDataSource"));
        Class objcInbox = MGDirectObjCInboxClass();
        if (objcInbox)
            %init(MGHiddenChatsRevealHooks, IGDirectInboxViewController = objcInbox);
        Class swiftInbox = MGDirectSwiftInboxClass();
        if (swiftInbox)
            %init(MGHiddenChatsRevealSwiftHooks, IGDirectInboxSwiftViewController = swiftInbox);
        if (NSClassFromString(@"IGSearchBarNewGroupFacepileButton"))
            %init(MGHiddenChatsShareRevealGestureHooks);
        if (NSClassFromString(@"IGDirectInboxSearchListAdapterDataSource"))
            %init(MGHiddenChatsInboxSearchHooks);
        if (NSClassFromString(@"IGDirectRecipientListViewController"))
            %init(MGHiddenChatsShareSheetHooks);
        if (NSClassFromString(@"IGDirectThreadCreationViewController"))
            %init(MGHiddenChatsThreadCreationHooks);
        if (NSClassFromString(@"IGDirectRecipientPickerViewController"))
            %init(MGHiddenChatsRecipientPickerHooks);
        %init(MGHiddenChatsNotificationHooks);
        %init(MGHiddenChatsBadgeHooks);

        [[NSNotificationCenter defaultCenter] addObserverForName:MGDirectHiddenChatsDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *notification) {
                                                          MGHiddenChatsGeneration++;
                                                          // Hiding a chat happens from the inbox the user is
                                                          // looking at, so the list has to re-diff now rather
                                                          // than on its next appearance.
                                                          [MGHiddenChatsRevealGestureTarget mg_reloadListForViewController:MGHiddenChatsVisibleInbox];
                                                      }];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *notification) {
                                                          MGDirectHiddenChatsNoteBackgrounded();
                                                          // A share sheet reveal never survives leaving the app,
                                                          // whatever the sheet's own lifecycle reported.
                                                          MGHiddenChatsEndShareReveal(@"app backgrounded");
                                                      }];
    });
}
