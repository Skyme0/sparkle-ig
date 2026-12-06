#import "MGDirectLocalSeen.h"
#import "MGDirectSeenContext.h"

#import <os/lock.h>

#import "MGStrings.h"

#import "../../Settings/MGSetting.h"
#import "../../Utils.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGNotificationCenter.h"
#import "../UI/MGUserListViewController.h"
#import "../Privacy/MGProtectedAccounts.h"

// Keep Seen Locally for chats never touches Instagram's receipt path: the receipt
// stays blocked by Manually Mark Seen exactly as before. Instead every chat read on
// this device records the server time of its newest message, and the hooks in
// DirectLocalSeen.x make Instagram's own unread getters answer from that record.
//
// Each record also keeps the newest time Instagram has a receipt for, so the eye
// button can show that the sender has not been told yet.
//
// Records are keyed by account: every participant of a chat sees the same thread
// id, so two accounts on one device would otherwise share a read state.

NSNotificationName const MGDirectLocalSeenDidChangeNotification = @"MGDirectLocalSeenDidChangeNotification";

static NSString *const kMGDirectLocalSeenRecordsKey = @"msgs_local_seen_threads";
static NSString *const kMGDirectLocalSeenLocalKey = @"local";
static NSString *const kMGDirectLocalSeenSentKey = @"sent";
static NSString *const kMGDirectLocalSeenUpdatedKey = @"updatedAt";
// Who the chat is with, for the list of chats seen locally.
static NSString *const kMGDirectLocalSeenChatKey = @"chat";
// A chat untouched for this long has been replaced by newer messages many times
// over, or abandoned; its record no longer decides anything.
static const NSTimeInterval kMGDirectLocalSeenRecordLifetime = 60 * 24 * 60 * 60;
static const NSTimeInterval kMGDirectLocalSeenSuspendDuration = 2.0;

static os_unfair_lock MGDirectLocalSeenLock = OS_UNFAIR_LOCK_INIT;
static NSMutableDictionary<NSString *, NSMutableDictionary *> *MGDirectLocalSeenRecords = nil;
static NSMutableDictionary<NSString *, NSNumber *> *MGDirectLocalSeenSuspendedUntil = nil;
static BOOL MGDirectLocalSeenSaveScheduled = NO;

BOOL MGDirectLocalSeenEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_manual_seen"] && [MGUtils getBoolPref:@"msgs_manual_seen_keep_local"];
}

BOOL MGDirectLocalSeenAppliesToThreadId(NSString *threadId) {
    // A protected one-to-one chat always sends real read receipts, and is never
    // shown as seen locally while the sender still sees it unread.
    if (MGIsProtectedScope(threadId))
        return NO;
    BOOL manualSeenEnabled = [MGUtils getBoolPref:@"msgs_manual_seen"];
    if (threadId.length == 0 || MGDirectManualSeenThreadCount(manualSeenEnabled) == 0)
        return manualSeenEnabled;
    BOOL listed = MGDirectManualSeenListContainsThreadId(threadId, manualSeenEnabled);
    return manualSeenEnabled ? !listed : listed;
}

static NSString *MGDirectLocalSeenKey(NSString *accountPK, NSString *threadId) {
    if (accountPK.length == 0 || threadId.length == 0)
        return nil;
    return [NSString stringWithFormat:@"%@|%@", accountPK, threadId];
}

// Caller holds the lock.
static void MGDirectLocalSeenLoadLocked(void) {
    if (MGDirectLocalSeenRecords)
        return;
    MGDirectLocalSeenRecords = [NSMutableDictionary dictionary];
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:kMGDirectLocalSeenRecordsKey];
    NSTimeInterval cutoff = NSDate.date.timeIntervalSince1970 - kMGDirectLocalSeenRecordLifetime;
    [stored enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSDictionary *record, __unused BOOL *stop) {
        if (![key isKindOfClass:NSString.class] || ![record isKindOfClass:NSDictionary.class])
            return;
        if ([record[kMGDirectLocalSeenUpdatedKey] doubleValue] < cutoff)
            return;
        MGDirectLocalSeenRecords[key] = [record mutableCopy];
    }];
}

// Caller holds the lock. Writes are coalesced: the unread getters run for every
// inbox row, and a chat that stays open records on every update.
static void MGDirectLocalSeenScheduleSaveLocked(void) {
    if (MGDirectLocalSeenSaveScheduled)
        return;
    MGDirectLocalSeenSaveScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        os_unfair_lock_lock(&MGDirectLocalSeenLock);
        MGDirectLocalSeenSaveScheduled = NO;
        NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithCapacity:MGDirectLocalSeenRecords.count];
        [MGDirectLocalSeenRecords enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSMutableDictionary *record, __unused BOOL *stop) {
            snapshot[key] = [record copy];
        }];
        os_unfair_lock_unlock(&MGDirectLocalSeenLock);
        [NSUserDefaults.standardUserDefaults setObject:snapshot forKey:kMGDirectLocalSeenRecordsKey];
    });
}

static void MGDirectLocalSeenPostChange(NSString *threadId) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:MGDirectLocalSeenDidChangeNotification
                                                          object:nil
                                                        userInfo:@{@"threadId" : threadId}];
    });
}

static void MGDirectLocalSeenAdvance(NSString *accountPK, NSString *threadId, NSDate *date, NSString *field) {
    NSString *key = MGDirectLocalSeenKey(accountPK, threadId);
    if (!key || ![date isKindOfClass:NSDate.class])
        return;
    NSTimeInterval ts = date.timeIntervalSince1970;
    if (ts <= 0)
        return;
    // A chat is read while it is open, so the open chat's context names it. That
    // context lives on the main thread.
    NSDictionary *chat = nil;
    if (NSThread.isMainThread) {
        MGDirectThreadContext *active = MGDirectActiveThreadContext();
        if ([active.threadId isEqualToString:threadId])
            chat = MGDirectThreadEntryFromContext(active);
    }

    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    MGDirectLocalSeenLoadLocked();
    NSMutableDictionary *record = MGDirectLocalSeenRecords[key];
    BOOL changed = NO;
    if (!record) {
        record = [NSMutableDictionary dictionary];
        MGDirectLocalSeenRecords[key] = record;
    }
    if ([record[field] doubleValue] < ts) {
        record[field] = @(ts);
        changed = YES;
    }
    if (chat && ![record[kMGDirectLocalSeenChatKey] isEqual:chat]) {
        record[kMGDirectLocalSeenChatKey] = chat;
        changed = YES;
    }
    // A receipt Instagram has also covers this device.
    if ([field isEqualToString:kMGDirectLocalSeenSentKey] && [record[kMGDirectLocalSeenLocalKey] doubleValue] < ts) {
        record[kMGDirectLocalSeenLocalKey] = @(ts);
        changed = YES;
    }
    if (changed) {
        record[kMGDirectLocalSeenUpdatedKey] = @(NSDate.date.timeIntervalSince1970);
        MGDirectLocalSeenScheduleSaveLocked();
    }
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);

    if (changed)
        MGDirectLocalSeenPostChange(threadId);
}

void MGDirectLocalSeenRecord(NSString *accountPK, NSString *threadId, NSDate *date) {
    MGDirectLocalSeenAdvance(accountPK, threadId, date, kMGDirectLocalSeenLocalKey);
}

void MGDirectLocalSeenRecordSent(NSString *accountPK, NSString *threadId, NSDate *date) {
    MGDirectLocalSeenAdvance(accountPK, threadId, date, kMGDirectLocalSeenSentKey);
}

static NSTimeInterval MGDirectLocalSeenValue(NSString *accountPK, NSString *threadId, NSString *field) {
    NSString *key = MGDirectLocalSeenKey(accountPK, threadId);
    if (!key)
        return 0;
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    MGDirectLocalSeenLoadLocked();
    NSTimeInterval value = [MGDirectLocalSeenRecords[key][field] doubleValue];
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
    return value;
}

NSDate *MGDirectLocalSeenDate(NSString *accountPK, NSString *threadId) {
    NSTimeInterval ts = MGDirectLocalSeenValue(accountPK, threadId, kMGDirectLocalSeenLocalKey);
    return ts > 0 ? [NSDate dateWithTimeIntervalSince1970:ts] : nil;
}

BOOL MGDirectLocalSeenReceiptPending(NSString *accountPK, NSString *threadId) {
    NSTimeInterval local = MGDirectLocalSeenValue(accountPK, threadId, kMGDirectLocalSeenLocalKey);
    NSTimeInterval sent = MGDirectLocalSeenValue(accountPK, threadId, kMGDirectLocalSeenSentKey);
    return local > 0 && local > sent;
}

// Caller holds the lock. Keys of this account's chats that read as seen here
// without a receipt, newest first.
static NSArray<NSString *> *MGDirectLocalSeenPendingKeysLocked(NSString *accountPK) {
    if (accountPK.length == 0)
        return @[];
    NSString *prefix = [accountPK stringByAppendingString:@"|"];
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    [MGDirectLocalSeenRecords enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSMutableDictionary *record, __unused BOOL *stop) {
        if ([key hasPrefix:prefix] && [record[kMGDirectLocalSeenLocalKey] doubleValue] > [record[kMGDirectLocalSeenSentKey] doubleValue])
            [keys addObject:key];
    }];
    [keys sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [MGDirectLocalSeenRecords[b][kMGDirectLocalSeenUpdatedKey] compare:MGDirectLocalSeenRecords[a][kMGDirectLocalSeenUpdatedKey]];
    }];
    return keys;
}

NSUInteger MGDirectLocalSeenPendingCount(NSString *accountPK) {
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    MGDirectLocalSeenLoadLocked();
    NSUInteger count = MGDirectLocalSeenPendingKeysLocked(accountPK).count;
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
    return count;
}

// Thread entries of the chats seen locally, newest first. A chat recorded before
// its name was kept only has its thread id.
static NSArray<NSDictionary *> *MGDirectLocalSeenPendingChats(NSString *accountPK) {
    NSMutableArray<NSDictionary *> *chats = [NSMutableArray array];
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    MGDirectLocalSeenLoadLocked();
    for (NSString *key in MGDirectLocalSeenPendingKeysLocked(accountPK)) {
        NSString *threadId = [key substringFromIndex:accountPK.length + 1];
        NSDictionary *chat = MGDirectLocalSeenRecords[key][kMGDirectLocalSeenChatKey];
        [chats addObject:[chat isKindOfClass:NSDictionary.class] ? chat : @{@"threadId" : threadId}];
    }
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
    return chats;
}

// Forgets the local read state of these chats: they show Instagram's own read
// state again. Receipts already sent are not affected.
static void MGDirectLocalSeenClearThreads(NSString *accountPK, NSArray<NSString *> *_Nullable threadIds) {
    if (accountPK.length == 0)
        return;
    NSString *prefix = [accountPK stringByAppendingString:@"|"];
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    MGDirectLocalSeenLoadLocked();
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    if (threadIds) {
        for (NSString *threadId in threadIds)
            [keys addObject:[prefix stringByAppendingString:threadId]];
    } else {
        for (NSString *key in MGDirectLocalSeenRecords)
            if ([key hasPrefix:prefix])
                [keys addObject:key];
    }
    [MGDirectLocalSeenRecords removeObjectsForKeys:keys];
    if (keys.count > 0)
        MGDirectLocalSeenScheduleSaveLocked();
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
    MGLog(@"Messages", @"[MartyGram LocalSeen] Reset %lu chats account=%@", (unsigned long)keys.count, accountPK);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:MGDirectLocalSeenDidChangeNotification object:nil userInfo:nil];
        [NSNotificationCenter.defaultCenter postNotificationName:MGSettingAccessoryTextDidChangeNotification object:nil];
    });
}

void MGDirectLocalSeenSuspend(NSString *threadId) {
    if (threadId.length == 0)
        return;
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    if (!MGDirectLocalSeenSuspendedUntil)
        MGDirectLocalSeenSuspendedUntil = [NSMutableDictionary dictionary];
    MGDirectLocalSeenSuspendedUntil[threadId] = @(CFAbsoluteTimeGetCurrent() + kMGDirectLocalSeenSuspendDuration);
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
}

BOOL MGDirectLocalSeenSuspended(NSString *threadId) {
    if (threadId.length == 0)
        return NO;
    os_unfair_lock_lock(&MGDirectLocalSeenLock);
    NSNumber *until = MGDirectLocalSeenSuspendedUntil[threadId];
    BOOL suspended = until && until.doubleValue > CFAbsoluteTimeGetCurrent();
    if (until && !suspended)
        [MGDirectLocalSeenSuspendedUntil removeObjectForKey:threadId];
    os_unfair_lock_unlock(&MGDirectLocalSeenLock);
    return suspended;
}

#pragma mark - List

@interface MGDirectLocalSeenThreadsViewController : MGUserListViewController
@property (nonatomic, strong) UIBarButtonItem *resetAllItem;
@end

@implementation MGDirectLocalSeenThreadsViewController

- (instancetype)init {
    if ((self = [super init])) {
        self.title = MGL(@"MESSAGES_MESSAGING_LOCALLY_SEEN_TITLE");
        self.emptyTitle = MGL(@"MESSAGES_DIRECT_AUTO_SAVE_NO_CHATS_YET_TEXT");
        self.emptySubtitle = MGL(@"MESSAGES_MESSAGING_LOCALLY_SEEN_EMPTY_SUBTITLE");
        self.emptyIconName = @"empty";
    }
    return self;
}

- (NSArray<UIBarButtonItem *> *)additionalTrailingBarItems {
    self.resetAllItem = MGMediaChromeTopBarButtonItemWithTint(@"trash", self, @selector(mg_resetAllTapped), [MGUtils MGColor_InstagramDestructive],
                                                               MGL(@"MESSAGES_MESSAGING_RESET_LOCAL_SEEN_TITLE"));
    return @[ self.resetAllItem ];
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (NSDictionary *chat in MGDirectLocalSeenPendingChats([MGUtils currentUserPK]))
        [items addObject:MGDirectUserListItemForThreadEntry(chat)];
    return items;
}

- (void)listDidUpdateItemCount:(NSUInteger)count {
    self.resetAllItem.enabled = count > 0;
}

- (void)didSelectItem:(MGUserListItem *)item {
    MGDirectOpenProfileForThreadEntry(item.representedObject);
}

// Swiping a chat away makes just that chat unread again.
- (void)didDeleteItem:(MGUserListItem *)item {
    NSString *threadId = [item.representedObject[@"threadId"] isKindOfClass:NSString.class] ? item.representedObject[@"threadId"] : nil;
    if (threadId.length > 0)
        MGDirectLocalSeenClearThreads([MGUtils currentUserPK], @[ threadId ]);
    [self reloadItems];
}

- (void)mg_resetAllTapped {
    __weak typeof(self) weakSelf = self;
    [MGIGAlertPresenter presentAlertFromViewController:self
                                                  title:MGL(@"MESSAGES_MESSAGING_RESET_LOCAL_SEEN_TITLE")
                                                message:MGL(@"MESSAGES_MESSAGING_RESET_LOCAL_SEEN_CONFIRM")
                                                actions:@[
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL") style:MGIGAlertActionStyleCancel handler:nil],
                                                    [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_RESET")
                                                                                style:MGIGAlertActionStyleDestructive
                                                                              handler:^{
                                                                                  MGDirectLocalSeenClearThreads([MGUtils currentUserPK], nil);
                                                                                  [weakSelf reloadItems];
                                                                                  MGNotify(kMGNotificationLocalSeenReset, MGL(@"MESSAGES_MESSAGING_LOCAL_SEEN_RESET_TOAST"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                ]];
}

@end

UIViewController *MGDirectLocalSeenListViewController(void) {
    return [[MGDirectLocalSeenThreadsViewController alloc] init];
}
