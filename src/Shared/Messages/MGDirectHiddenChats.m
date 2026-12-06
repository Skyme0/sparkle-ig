#import "MGStrings.h"
#import "MGDirectHiddenChats.h"

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Shared/UI/MGUserListViewController.h"
#import "../../Utils.h"
#import "MGDirectAddThreadPrompt.h"
#import "MGDirectHiddenChatsLockManager.h"
#import "MGDirectUserResolver.h"

#import "../../Networking/MGInstagramAPI.h"

#import "../Gallery/MGGalleryLockViewController.h"

NSNotificationName const MGDirectHiddenChatsDidChangeNotification = @"MGDirectHiddenChatsDidChangeNotification";

static NSString *const kMGHiddenChatsListKey = @"msgs_hidden_chats_list";

// Cached list plus a membership set for the inbox filter, which runs once per
// thread on every list diff. Rebuilt whenever the effective (account-namespaced)
// key changes, so switching accounts cannot leak one account's list into another.
static NSArray<NSDictionary *> *MGHiddenChatsCache;
static NSSet<NSString *> *MGHiddenChatIdsCache;
static NSString *MGHiddenChatsCachedKey;
static BOOL MGHiddenChatsRevealed = NO;

#pragma mark - Value helpers

static NSString *MGHiddenChatsString(id value) {
    if ([value isKindOfClass:[NSString class]])
        return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]])
        return [(NSNumber *)value stringValue];
    return nil;
}

static NSArray<NSString *> *MGHiddenChatsUserPKs(NSArray *users) {
    if (![users isKindOfClass:[NSArray class]])
        return @[];
    NSMutableArray<NSString *> *pks = [NSMutableArray array];
    for (id user in users) {
        NSString *pk = [user isKindOfClass:[NSDictionary class]] ? MGHiddenChatsString(((NSDictionary *)user)[@"pk"]) : nil;
        if (pk.length > 0 && ![pks containsObject:pk])
            [pks addObject:pk];
    }
    return [pks sortedArrayUsingSelector:@selector(compare:)];
}

BOOL MGDirectHiddenChatsEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_hidden_chats"];
}

#pragma mark - Store

static NSArray<NSDictionary *> *MGHiddenChatListFromRawValue(id rawStored) {
    NSArray *stored = [rawStored isKindOfClass:[NSArray class]] ? rawStored : nil;
    NSMutableArray<NSDictionary *> *threads = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (id value in stored ?: @[]) {
        NSDictionary *dict = [value isKindOfClass:[NSDictionary class]] ? value : nil;
        NSString *threadId = MGHiddenChatsString(dict[@"threadId"]);
        if (threadId.length == 0 || [seen containsObject:threadId])
            continue;
        [seen addObject:threadId];

        NSMutableDictionary *entry = [NSMutableDictionary dictionary];
        entry[@"threadId"] = threadId;
        entry[@"threadName"] = MGHiddenChatsString(dict[@"threadName"]) ?: @"";
        entry[@"isGroup"] = @([dict[@"isGroup"] respondsToSelector:@selector(boolValue)] ? [dict[@"isGroup"] boolValue] : NO);
        entry[@"users"] = [dict[@"users"] isKindOfClass:[NSArray class]] ? dict[@"users"] : @[];
        if (dict[@"addedAt"])
            entry[@"addedAt"] = dict[@"addedAt"];
        NSString *groupPhotoUrl = MGHiddenChatsString(dict[@"groupPhotoUrl"]);
        if (groupPhotoUrl.length)
            entry[@"groupPhotoUrl"] = groupPhotoUrl;
        // Set only when MartyGram is the one that muted the thread, so unhiding never
        // unmutes a chat the user had muted themselves before hiding it. Messages and
        // calls are separate server states and are tracked separately.
        for (NSString *flagKey in @[ @"mg_muted", @"mg_muted_calls" ]) {
            if ([dict[flagKey] respondsToSelector:@selector(boolValue)] && [dict[flagKey] boolValue])
                entry[flagKey] = @(YES);
        }
        [threads addObject:entry.copy];
    }

    return threads.copy;
}

static void MGHiddenChatsUpdateCaches(NSArray<NSDictionary *> *threads) {
    MGHiddenChatsCache = [threads copy] ?: @[];
    NSMutableSet<NSString *> *threadIds = [NSMutableSet set];
    for (NSDictionary *entry in MGHiddenChatsCache) {
        NSString *threadId = MGHiddenChatsString(entry[@"threadId"]);
        if (threadId.length > 0)
            [threadIds addObject:threadId];
    }
    MGHiddenChatIdsCache = threadIds.copy;
}

NSArray<NSDictionary *> *MGDirectHiddenChatList(void) {
    NSString *effectiveKey = MGEffectivePreferenceKey(kMGHiddenChatsListKey);
    if (!MGHiddenChatsCache || ![effectiveKey isEqualToString:MGHiddenChatsCachedKey]) {
        MGHiddenChatsCachedKey = effectiveKey;
        MGHiddenChatsUpdateCaches(MGHiddenChatListFromRawValue(MGPreferenceObjectForKey(kMGHiddenChatsListKey)));
    }
    return MGHiddenChatsCache;
}

NSUInteger MGDirectHiddenChatCount(void) {
    return MGDirectHiddenChatList().count;
}

static void MGHiddenChatSetList(NSArray<NSDictionary *> *threads) {
    NSArray *normalized = MGHiddenChatListFromRawValue(threads);
    MGPreferenceSetObject(normalized, kMGHiddenChatsListKey);
    MGHiddenChatsCachedKey = MGEffectivePreferenceKey(kMGHiddenChatsListKey);
    MGHiddenChatsUpdateCaches(normalized);
    [[NSNotificationCenter defaultCenter] postNotificationName:MGDirectHiddenChatsDidChangeNotification object:nil];
}

BOOL MGDirectHiddenChatListContainsThreadId(NSString *threadId) {
    NSString *normalized = MGHiddenChatsString(threadId);
    if (normalized.length == 0)
        return NO;
    // Always go through the list (cheap once cached) so membership matches the
    // current account rather than whichever one was last read.
    (void)MGDirectHiddenChatList();
    return [MGHiddenChatIdsCache containsObject:normalized];
}

BOOL MGDirectHiddenChatListContainsParticipants(NSArray<NSString *> *userPKs, BOOL isGroup) {
    if (userPKs.count == 0)
        return NO;
    NSArray<NSString *> *sorted = [userPKs sortedArrayUsingSelector:@selector(compare:)];
    for (NSDictionary *entry in MGDirectHiddenChatList()) {
        if ([entry[@"isGroup"] boolValue] != isGroup)
            continue;
        NSArray<NSString *> *storedPKs = MGHiddenChatsUserPKs(entry[@"users"]);
        if (storedPKs.count > 0 && [storedPKs isEqualToArray:sorted])
            return YES;
    }
    return NO;
}

BOOL MGDirectHiddenChatListContainsContext(MGDirectThreadContext *context) {
    if (!context)
        return NO;
    if (MGDirectHiddenChatListContainsThreadId(context.threadId))
        return YES;
    // Thread ids are not stable for the life of a conversation: accepting a
    // request or re-creating a group hands the same people a new id. Matching the
    // participant set keeps a chat hidden across that, which matters because the
    // user cannot re-hide a chat they never see reappear.
    return MGDirectHiddenChatListContainsParticipants(MGHiddenChatsUserPKs(context.users), context.isGroup);
}

#pragma mark - Native mute

// Hiding a chat only takes it out of the inbox. A push for it is handed to iOS by the
// server, and once iOS has an alert nothing in the app can take the banner or the
// vibration back, so silencing a hidden chat has to happen on the account. Instagram's
// own mute sheet writes three independent states; the two that stop a device waking up
// are muted messages and muted calls, and both are set here. The third, "Hide message
// previews", only empties the banner and still delivers the push, so it is no use for
// this and is left alone.

static NSString *const kMGHiddenChatsMutedFlagKey = @"mg_muted";
static NSString *const kMGHiddenChatsCallsMutedFlagKey = @"mg_muted_calls";

static BOOL MGHiddenChatsNativeMuteEnabled(void) {
    return MGDirectHiddenChatsEnabled() && [MGUtils getBoolPref:@"msgs_hidden_chats_mute_notifications"];
}

// Records which of the two mutes MartyGram is the one holding. Unhiding restores only
// what it muted, so a chat the user had already muted stays muted afterwards.
static void MGHiddenChatsSetMutedFlag(NSString *threadId, NSString *flagKey, BOOL muted) {
    NSMutableArray<NSDictionary *> *threads = [MGDirectHiddenChatList() mutableCopy];
    for (NSUInteger index = 0; index < threads.count; index++) {
        if (![threads[index][@"threadId"] isEqualToString:threadId])
            continue;
        if ([threads[index][flagKey] boolValue] == muted)
            return;
        NSMutableDictionary *entry = [threads[index] mutableCopy];
        if (muted)
            entry[flagKey] = @(YES);
        else
            [entry removeObjectForKey:flagKey];
        threads[index] = entry.copy;
        MGHiddenChatSetList(threads);
        return;
    }
}

static BOOL MGHiddenChatsRequestSucceeded(NSDictionary *response, NSError *error) {
    if (error)
        return NO;
    id status = response[@"status"];
    return ![status isKindOfClass:[NSString class]] || ![(NSString *)status isEqualToString:@"fail"];
}

static void MGHiddenChatsUnmuteThreadId(NSString *threadId, BOOL messages, BOOL calls) {
    if (threadId.length == 0)
        return;
    if (messages)
        [MGInstagramAPI setThreadMuted:NO
                               threadId:threadId
                             completion:^(NSDictionary *response, NSError *error) {
                                 MGLog(@"Messages", @"[MartyGram HiddenChats] Unmute messages threadId=%@ ok=%d", threadId,
                                        MGHiddenChatsRequestSucceeded(response, error));
                             }];
    if (calls)
        [MGInstagramAPI setThreadCallsMuted:NO
                                    threadId:threadId
                                  completion:^(NSDictionary *response, NSError *error) {
                                      MGLog(@"Messages", @"[MartyGram HiddenChats] Unmute calls threadId=%@ ok=%d", threadId,
                                             MGHiddenChatsRequestSucceeded(response, error));
                                  }];
}

// Muting calls is not simply the messages call with another action name: the endpoint
// answers OK whether or not anything moved, so the write is read back and the flag only
// recorded once the server agrees. Failing is logged and left alone rather than pilled,
// since messages are the part of a hidden chat that actually goes off.
static void MGHiddenChatsMuteCallsThreadId(NSString *threadId) {
    [MGInstagramAPI
        setThreadCallsMuted:YES
                   threadId:threadId
                 completion:^(NSDictionary *response, NSError *callError) {
                     if (!MGHiddenChatsRequestSucceeded(response, callError)) {
                         MGLog(@"Messages", @"[MartyGram HiddenChats] Call mute rejected threadId=%@ error=%@",
                                threadId, callError.localizedDescription ?: @"(server)");
                         return;
                     }
                     [MGInstagramAPI fetchThreadMuteStateForThreadId:threadId
                                                           completion:^(NSNumber *recheckedMessages, NSNumber *recheckedCalls, NSError *recheckError) {
                                                               (void)recheckedMessages;
                                                               (void)recheckError;
                                                               BOOL applied = recheckedCalls != nil && recheckedCalls.boolValue;
                                                               MGLog(@"Messages", @"[MartyGram HiddenChats] Call mute threadId=%@ calls=%@ applied=%d",
                                                                      threadId, recheckedCalls ?: @"(unknown)", applied);
                                                               if (applied)
                                                                   MGHiddenChatsSetMutedFlag(threadId, kMGHiddenChatsCallsMutedFlagKey, YES);
                                                           }];
                 }];
}

static void MGHiddenChatsMuteThreadId(NSString *threadId) {
    if (threadId.length == 0 || !MGHiddenChatsNativeMuteEnabled())
        return;
    [MGInstagramAPI
        fetchThreadMuteStateForThreadId:threadId
                             completion:^(NSNumber *messagesMuted, NSNumber *callsMuted, NSError *error) {
                                 MGLog(@"Messages", @"[MartyGram HiddenChats] Mute state threadId=%@ messages=%@ calls=%@ error=%@",
                                        threadId, messagesMuted ?: @"(unknown)", callsMuted ?: @"(unknown)",
                                        error.localizedDescription ?: @"(none)");

                                 // Already muted by the user: leave it, and leave the flag
                                 // unset so unhiding does not turn their own mute off.
                                 if (!(messagesMuted != nil && messagesMuted.boolValue)) {
                                     [MGInstagramAPI
                                         setThreadMuted:YES
                                               threadId:threadId
                                             completion:^(NSDictionary *response, NSError *muteError) {
                                                 if (!MGHiddenChatsRequestSucceeded(response, muteError)) {
                                                     MGLog(@"Messages", @"[MartyGram HiddenChats] Mute failed threadId=%@ error=%@",
                                                            threadId, muteError.localizedDescription ?: @"(server)");
                                                     // Worth saying out loud: the chat is out of
                                                     // the inbox but its pushes still arrive,
                                                     // which looks like the hide itself failed.
                                                     MGNotify(kMGNotificationDirectHiddenChat,
                                                               MGL(@"MESSAGES_HIDDEN_CHATS_MUTE_FAILED_TITLE"),
                                                               MGL(@"MESSAGES_HIDDEN_CHATS_MUTE_FAILED_SUBTITLE"),
                                                               @"error_filled",
                                                               MGNotificationToneError);
                                                     return;
                                                 }
                                                 MGHiddenChatsSetMutedFlag(threadId, kMGHiddenChatsMutedFlagKey, YES);
                                             }];
                                 }

                                 if (callsMuted != nil && callsMuted.boolValue)
                                     return;
                                 // A call rings and vibrates on its own, so muting messages
                                 // alone would leave the loudest way in wide open.
                                 MGHiddenChatsMuteCallsThreadId(threadId);
                             }];
}

BOOL MGDirectHiddenChatsSuppressesNotification(NSString *threadId, NSString *userPK) {
    // Same switch as the account mute: hiding a chat is a statement about not hearing
    // from it, and MartyGram announcing that the person is typing would walk straight
    // through a mute the user set for exactly that reason.
    if (!MGHiddenChatsNativeMuteEnabled() || MGDirectHiddenChatsRevealed())
        return NO;
    if (MGDirectHiddenChatListContainsThreadId(threadId))
        return YES;
    NSString *pk = MGHiddenChatsString(userPK);
    // Matched as a whole participant set, so a member of a hidden group whose own
    // 1:1 is visible keeps their notifications.
    return pk.length > 0 && MGDirectHiddenChatListContainsParticipants(@[ pk ], NO);
}

void MGDirectHiddenChatsSyncNativeMute(BOOL mute) {
    for (NSDictionary *entry in MGDirectHiddenChatList()) {
        NSString *threadId = MGHiddenChatsString(entry[@"threadId"]);
        if (threadId.length == 0)
            continue;
        if (mute) {
            MGHiddenChatsMuteThreadId(threadId);
            continue;
        }
        BOOL messages = [entry[kMGHiddenChatsMutedFlagKey] boolValue];
        BOOL calls = [entry[kMGHiddenChatsCallsMutedFlagKey] boolValue];
        if (!messages && !calls)
            continue;
        MGHiddenChatsUnmuteThreadId(threadId, messages, calls);
        MGHiddenChatsSetMutedFlag(threadId, kMGHiddenChatsMutedFlagKey, NO);
        MGHiddenChatsSetMutedFlag(threadId, kMGHiddenChatsCallsMutedFlagKey, NO);
    }
}

// Entry-shaped hide, shared by the inbox menu and the list's own add button so both
// land in the same store and pick up the same mute.
static void MGHiddenChatsHideThreadEntry(NSDictionary *entry) {
    NSString *threadId = MGHiddenChatsString(entry[@"threadId"]);
    if (threadId.length == 0)
        return;

    NSMutableArray<NSDictionary *> *threads = [MGDirectHiddenChatList() mutableCopy];
    NSMutableDictionary *merged = [entry mutableCopy];
    merged[@"addedAt"] = @([[NSDate date] timeIntervalSince1970]);

    NSInteger existingIndex = -1;
    for (NSInteger idx = 0; idx < (NSInteger)threads.count; idx++) {
        if ([threads[idx][@"threadId"] isEqualToString:threadId]) {
            existingIndex = idx;
            break;
        }
    }
    if (existingIndex >= 0) {
        threads[existingIndex] = merged.copy;
    } else {
        [threads addObject:merged.copy];
    }
    MGHiddenChatSetList(threads);
    MGHiddenChatsMuteThreadId(threadId);
    MGLog(@"Messages", @"[MartyGram HiddenChats] Hid thread threadId=%@ name=%@ isGroup=%d count=%lu",
           threadId,
           merged[@"threadName"] ?: @"",
           [merged[@"isGroup"] boolValue],
           (unsigned long)threads.count);
}

void MGDirectHideThreadWithContext(MGDirectThreadContext *context) {
    NSDictionary *entry = MGDirectThreadEntryFromContext(context);
    if (MGHiddenChatsString(entry[@"threadId"]).length == 0) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Ignored hide: missing threadId context=%@", context);
        return;
    }
    MGHiddenChatsHideThreadEntry(entry);
}

void MGDirectUnhideThreadId(NSString *threadId) {
    NSString *normalized = MGHiddenChatsString(threadId);
    if (normalized.length == 0)
        return;
    NSMutableArray<NSDictionary *> *threads = [MGDirectHiddenChatList() mutableCopy];
    NSUInteger before = threads.count;
    BOOL restoresMessageMute = NO;
    BOOL restoresCallMute = NO;
    for (NSDictionary *entry in threads) {
        if (![entry[@"threadId"] isEqualToString:normalized])
            continue;
        restoresMessageMute = [entry[kMGHiddenChatsMutedFlagKey] boolValue];
        restoresCallMute = [entry[kMGHiddenChatsCallsMutedFlagKey] boolValue];
    }
    [threads filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *entry, NSDictionary *bindings) {
                 (void)bindings;
                 return ![entry[@"threadId"] isEqualToString:normalized];
             }]];
    MGHiddenChatSetList(threads);
    if (restoresMessageMute || restoresCallMute)
        MGHiddenChatsUnmuteThreadId(normalized, restoresMessageMute, restoresCallMute);
    MGLog(@"Messages", @"[MartyGram HiddenChats] Unhid thread threadId=%@ before=%lu after=%lu",
           normalized,
           (unsigned long)before,
           (unsigned long)threads.count);
}

#pragma mark - Reveal state

MGDirectHiddenChatsRevealReset MGDirectHiddenChatsRevealResetMode(void) {
    NSString *mode = [MGUtils getStringPref:@"msgs_hidden_chats_reveal_reset"];
    if ([mode isEqualToString:@"background"])
        return MGDirectHiddenChatsRevealResetBackgrounded;
    if ([mode isEqualToString:@"never"])
        return MGDirectHiddenChatsRevealResetNever;
    return MGDirectHiddenChatsRevealResetLeavingInbox;
}

BOOL MGDirectHiddenChatsRevealed(void) {
    return MGHiddenChatsRevealed;
}

void MGDirectSetHiddenChatsRevealed(BOOL revealed) {
    if (MGHiddenChatsRevealed == revealed)
        return;
    MGHiddenChatsRevealed = revealed;
    if (!revealed) {
        // Every way a reveal ends comes through here, so this is the one place that
        // has to re-arm the lock; leaving it unlocked would make the next reveal
        // free for as long as the app stayed alive.
        [[MGDirectHiddenChatsLockManager sharedManager] lockContent];
    }
    MGLog(@"Messages", @"[MartyGram HiddenChats] Reveal state changed revealed=%d count=%lu",
           revealed,
           (unsigned long)MGDirectHiddenChatCount());
    [[NSNotificationCenter defaultCenter] postNotificationName:MGDirectHiddenChatsDidChangeNotification object:nil];
}

void MGDirectToggleHiddenChatsRevealed(void) {
    MGDirectSetHiddenChatsRevealed(!MGHiddenChatsRevealed);
}

void MGDirectHiddenChatsNoteLeftInbox(void) {
    if (MGDirectHiddenChatsRevealResetMode() == MGDirectHiddenChatsRevealResetLeavingInbox)
        MGDirectSetHiddenChatsRevealed(NO);
}

void MGDirectHiddenChatsNoteBackgrounded(void) {
    // Backgrounding ends a reveal in both timed modes; only "never" survives it.
    if (MGDirectHiddenChatsRevealResetMode() != MGDirectHiddenChatsRevealResetNever)
        MGDirectSetHiddenChatsRevealed(NO);
}

BOOL MGDirectHiddenChatsShouldFilterInbox(void) {
    if (!MGDirectHiddenChatsEnabled() || MGHiddenChatsRevealed)
        return NO;
    return MGDirectHiddenChatCount() > 0;
}

#pragma mark - Menu action

NSString *MGDirectHiddenChatsMenuActionTitle(MGDirectThreadContext *context) {
    if (context.threadId.length == 0)
        return nil;
    return MGDirectHiddenChatListContainsContext(context)
               ? MGL(@"MESSAGES_HIDDEN_CHATS_MENU_UNHIDE_ACTION")
               : MGL(@"MESSAGES_HIDDEN_CHATS_MENU_HIDE_ACTION");
}

static void MGHiddenChatsNotifyToggle(MGDirectThreadContext *context, BOOL hidden) {
    NSString *name = MGDirectHandleNameForThreadContext(context) ?: MGL(@"MESSAGES_HIDDEN_CHATS_UNKNOWN_CHAT_TEXT");
    MGNotify(kMGNotificationDirectHiddenChat,
              hidden ? [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_HIDDEN_FORMAT"), name]
                     : [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_UNHIDDEN_FORMAT"), name],
              hidden ? MGL(@"MESSAGES_HIDDEN_CHATS_HIDDEN_SUBTITLE") : nil,
              hidden ? @"messages_off" : @"messages",
              MGNotificationToneInfo);
}

void MGDirectHiddenChatsToggleThread(MGDirectThreadContext *context, UIViewController *presenter) {
    (void)presenter;
    if (context.threadId.length == 0) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Toggle skipped: no thread context");
        return;
    }

    // Both directions confirm. Either one silently rearranges the inbox from a
    // context menu the user may have opened by accident, and unhiding puts a chat
    // back in a list other people can see over the user's shoulder.
    BOOL hidden = MGDirectHiddenChatListContainsContext(context);
    NSString *name = MGDirectHandleNameForThreadContext(context) ?: MGL(@"MESSAGES_HIDDEN_CHATS_UNKNOWN_CHAT_TEXT");
    NSString *threadId = context.threadId;

    void (^toggle)(void) = ^{
        if (hidden)
            MGDirectUnhideThreadId(threadId);
        else
            MGDirectHideThreadWithContext(context);
        MGHiddenChatsNotifyToggle(context, !hidden);
    };

    NSString *title = hidden ? MGL(@"MESSAGES_HIDDEN_CHATS_CONFIRM_UNHIDE_TITLE")
                             : MGL(@"MESSAGES_HIDDEN_CHATS_CONFIRM_HIDE_TITLE");
    NSString *format = hidden ? MGL(@"MESSAGES_HIDDEN_CHATS_CONFIRM_UNHIDE_MESSAGE_FORMAT")
                              : MGL(@"MESSAGES_HIDDEN_CHATS_CONFIRM_HIDE_MESSAGE_FORMAT");
    [MGUtils showConfirmation:toggle title:title message:[NSString stringWithFormat:format, name]];
}

#pragma mark - Hidden chats list

@interface MGDirectHiddenChatsViewController : MGUserListViewController
@property (nonatomic, assign) BOOL mg_locked;
@property (nonatomic, assign) BOOL mg_promptShown;
@end

@implementation MGDirectHiddenChatsViewController

- (instancetype)init {
    if ((self = [super init])) {
        self.title = MGL(@"MESSAGES_HIDDEN_CHATS_LIST_TITLE");
        self.infoText = MGL(@"MESSAGES_HIDDEN_CHATS_LIST_INFO");
        self.showsAddButton = YES;
        // The list is the other way into the hidden chats, so it answers to the same
        // lock the reveal does. Locked state is decided at init and the rows are
        // withheld until it clears, rather than drawn and then covered.
        _mg_locked = [[MGDirectHiddenChatsLockManager sharedManager] requiresAuthentication];
        [self mg_applyEmptyState];
    }
    return self;
}

/// Leaving the list re-arms the lock, for the same reason a reveal ending does: the
/// unlock it was granted would otherwise make the next reveal free. Only when the list
/// is actually going away, so pushing a profile from a row and coming back does not
/// leave the user looking at rows the lock now considers hidden.
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.isMovingFromParentViewController && !self.isBeingDismissed)
        return;
    if (MGDirectHiddenChatsRevealed())
        return;
    [[MGDirectHiddenChatsLockManager sharedManager] lockContent];
}

- (void)mg_applyEmptyState {
    self.emptyTitle = self.mg_locked ? MGL(@"MESSAGES_HIDDEN_CHATS_LIST_LOCKED_TITLE")
                                      : MGL(@"MESSAGES_HIDDEN_CHATS_LIST_EMPTY_TITLE");
    self.emptySubtitle = self.mg_locked ? MGL(@"MESSAGES_HIDDEN_CHATS_LIST_LOCKED_SUBTITLE")
                                         : MGL(@"MESSAGES_HIDDEN_CHATS_LIST_EMPTY_SUBTITLE");
}

/// The locked state is decided at init, which can be well before the screen is shown.
/// An unlock granted in between (the settings row authenticates before pushing) has to
/// be picked up here, or the list would sit on its locked empty state.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!self.mg_locked || [[MGDirectHiddenChatsLockManager sharedManager] requiresAuthentication])
        return;
    self.mg_locked = NO;
    [self mg_applyEmptyState];
    [self reloadItems];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.mg_locked || self.mg_promptShown)
        return;
    self.mg_promptShown = YES;
    __weak __typeof(self) weakSelf = self;
    MGDirectHiddenChatsAuthenticate(self, ^(BOOL granted) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf)
            return;
        if (!granted) {
            // Cancelled or failed: leave rather than sit on an empty page that looks
            // like the list itself is empty.
            if (strongSelf.navigationController.viewControllers.firstObject != strongSelf)
                [strongSelf.navigationController popViewControllerAnimated:YES];
            else
                [strongSelf dismissViewControllerAnimated:YES completion:nil];
            return;
        }
        strongSelf.mg_locked = NO;
        [strongSelf mg_applyEmptyState];
        [strongSelf reloadItems];
    });
}

- (NSString *)displayNameForEntry:(NSDictionary *)entry {
    return MGDirectDisplayNameForThreadEntry(entry) ?: MGL(@"MESSAGES_HIDDEN_CHATS_UNKNOWN_CHAT_TEXT");
}

- (NSString *)handleNameForEntry:(NSDictionary *)entry {
    return MGDirectHandleNameForThreadEntry(entry) ?: [self displayNameForEntry:entry];
}

- (NSArray<MGUserListItem *> *)buildItems {
    if (self.mg_locked)
        return @[];
    NSArray<NSDictionary *> *threads = [MGDirectHiddenChatList() sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSNumber *aAdded = [a[@"addedAt"] respondsToSelector:@selector(compare:)] ? a[@"addedAt"] : @0;
        NSNumber *bAdded = [b[@"addedAt"] respondsToSelector:@selector(compare:)] ? b[@"addedAt"] : @0;
        return [bAdded compare:aAdded];
    }];

    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *entry in threads) {
        MGUserListItem *item = [MGUserListItem new];
        item.representedObject = entry;

        if ([entry[@"isGroup"] boolValue]) {
            item.isGroup = YES;
            item.title = [self displayNameForEntry:entry];
            item.subtitle = MGDirectParticipantSubtitleForThreadEntry(entry);
            NSString *threadId = [entry[@"threadId"] isKindOfClass:[NSString class]] ? entry[@"threadId"] : nil;
            NSString *groupPhotoUrl = [entry[@"groupPhotoUrl"] isKindOfClass:[NSString class]] ? entry[@"groupPhotoUrl"] : nil;
            // Same synthetic key the other DM thread lists use, so a group photo
            // fetched by one of them is reused here.
            if (threadId.length)
                item.pk = [@"grp_" stringByAppendingString:threadId];
            item.avatarURLString = groupPhotoUrl;
        } else {
            NSArray *users = [entry[@"users"] isKindOfClass:[NSArray class]] ? entry[@"users"] : @[];
            NSString *pk = nil, *username = nil, *fullName = nil, *profilePicUrl = nil;
            for (NSDictionary *user in users) {
                if (!pk.length && [user[@"pk"] isKindOfClass:[NSString class]])
                    pk = user[@"pk"];
                if (!username.length && [user[@"username"] isKindOfClass:[NSString class]])
                    username = user[@"username"];
                if (!fullName.length && [user[@"fullName"] isKindOfClass:[NSString class]])
                    fullName = user[@"fullName"];
                if (!profilePicUrl.length && [user[@"profilePicUrl"] isKindOfClass:[NSString class]])
                    profilePicUrl = user[@"profilePicUrl"];
                if (pk.length && username.length && fullName.length && profilePicUrl.length)
                    break;
            }
            if (!profilePicUrl.length && pk.length)
                profilePicUrl = mgDirectUserResolverProfilePicURLStringForPK(pk);
            item.title = username.length ? [@"@" stringByAppendingString:username] : [self displayNameForEntry:entry];
            item.subtitle = username.length ? (fullName.length ? fullName : nil) : nil;
            item.pk = pk;
            item.avatarURLString = profilePicUrl;
        }
        [items addObject:item];
    }
    return items;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    if (self.mg_locked) {
        self.title = MGL(@"MESSAGES_HIDDEN_CHATS_LIST_TITLE");
        return;
    }
    self.title = count > 0
                     ? [NSString stringWithFormat:@"%lu %@", (unsigned long)count, MGL(@"MESSAGES_HIDDEN_CHATS_LIST_TITLE")]
                     : MGL(@"MESSAGES_HIDDEN_CHATS_LIST_TITLE");
}

- (void)didSelectItem:(MGUserListItem *)item {
    MGDirectOpenProfileForThreadEntry(item.representedObject);
}

- (void)didTapAdd {
    MGDirectAddThreadPromptCopy *copy = [MGDirectAddThreadPromptCopy new];
    copy.promptTitle = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_TITLE");
    copy.promptMessage = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_MESSAGE");
    copy.confirmTitle = MGL(@"MESSAGES_HIDDEN_CHATS_CONFIRM_HIDE_TITLE");
    copy.errorTitle = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_ERROR_TITLE");
    copy.userNotFoundFormat = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_USER_NOT_FOUND_FORMAT");
    copy.noThreadFormat = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_NO_THREAD_FORMAT");
    copy.unresolvedUserText = MGL(@"MESSAGES_HIDDEN_CHATS_ADD_CHAT_NO_USER_ID_TEXT");

    __weak __typeof(self) weakSelf = self;
    MGDirectPresentAddThreadPrompt(self, copy, ^(NSDictionary *entry, NSString *username) {
        NSString *threadId = MGHiddenChatsString(entry[@"threadId"]);
        if (MGDirectHiddenChatListContainsThreadId(threadId)) {
            MGNotify(kMGNotificationDirectHiddenChat,
                      [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_ALREADY_HIDDEN_FORMAT"),
                                                 [@"@" stringByAppendingString:username]],
                      nil,
                      @"messages_off",
                      MGNotificationToneInfo);
            return;
        }
        MGHiddenChatsHideThreadEntry(entry);
        MGNotify(kMGNotificationDirectHiddenChat,
                  [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_HIDDEN_FORMAT"), [@"@" stringByAppendingString:username]],
                  MGL(@"MESSAGES_HIDDEN_CHATS_HIDDEN_SUBTITLE"),
                  @"messages_off",
                  MGNotificationToneInfo);
        [weakSelf reloadItems];
    });
}

- (void)didDeleteItem:(MGUserListItem *)item {
    NSDictionary *entry = item.representedObject;
    NSString *threadId = [entry[@"threadId"] isKindOfClass:[NSString class]] ? entry[@"threadId"] : nil;
    if (threadId.length == 0)
        return;
    NSString *name = [self handleNameForEntry:entry];
    MGDirectUnhideThreadId(threadId);
    MGNotify(kMGNotificationDirectHiddenChat,
              [NSString stringWithFormat:MGL(@"MESSAGES_HIDDEN_CHATS_UNHIDDEN_FORMAT"), name],
              nil,
              @"messages",
              MGNotificationToneInfo);
    [self reloadItems];
}

@end

void MGDirectHiddenChatsAuthenticate(UIViewController *presenter, void (^completion)(BOOL granted)) {
    if (!completion)
        return;
    MGDirectHiddenChatsLockManager *manager = [MGDirectHiddenChatsLockManager sharedManager];
    if (![manager requiresAuthentication]) {
        completion(YES);
        return;
    }
    UIViewController *host = presenter ?: topMostController();
    if (!host) {
        MGLog(@"Messages", @"[MartyGram HiddenChats] Unlock skipped: no view controller to present from");
        completion(NO);
        return;
    }
    // Biometrics first, keypad only on a real failure. Cancelling leaves the list
    // hidden rather than falling through.
    [MGGalleryLockViewController presentUnlockForManager:manager
                                       fromViewController:host
                                               completion:^(BOOL success) {
                                                   completion(success);
                                               }];
}

UIViewController *MGDirectHiddenChatsListViewController(void) {
    return [MGDirectHiddenChatsViewController new];
}
