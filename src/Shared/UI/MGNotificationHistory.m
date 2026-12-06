#import "MGNotificationHistory.h"

#import "../../Utils.h"
#import "../Account/MGAccountManager.h"
#import "../MGStoragePaths.h"
#import "../Privacy/MGProtectedAccounts.h"

NSString *const kMGNotificationHistoryEnabledKey = @"notifs_history_enabled";
NSString *const kMGNotificationHistoryDidChangeNotification = @"MGNotificationHistoryDidChangeNotification";

NSString *const kMGNotificationHistoryIdentifierKey = @"id";
NSString *const kMGNotificationHistoryTitleKey = @"title";
NSString *const kMGNotificationHistorySubtitleKey = @"subtitle";
NSString *const kMGNotificationHistoryIconKey = @"icon";
NSString *const kMGNotificationHistoryToneKey = @"tone";
NSString *const kMGNotificationHistoryDateKey = @"date";
NSString *const kMGNotificationHistoryAccountKey = @"account";

const NSUInteger kMGNotificationHistoryLimit = 500;

// Writes are coalesced: a burst of toasts (a bulk download, a presence sweep)
// becomes one file write shortly after the last of them.
static const NSTimeInterval kMGNotificationHistoryWriteDelay = 1.5;

static NSMutableArray<NSDictionary *> *sMGHistoryEntries; // oldest first
static BOOL sMGHistoryLoaded;
static BOOL sMGHistoryWriteScheduled;

static dispatch_queue_t MGNotificationHistoryQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.martygram.notificationhistory", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSString *MGNotificationHistoryFilePath(void) {
    NSString *root = [[MGStoragePaths downloadsDirectory] stringByDeletingLastPathComponent];
    NSString *directory = [root stringByAppendingPathComponent:@"NotificationHistory"];
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    return [directory stringByAppendingPathComponent:@"history.json"];
}

#pragma mark - Pure helpers

NSDictionary *MGNotificationHistoryMakeEntry(NSString *identifier,
                                             NSString *title,
                                             NSString *subtitle,
                                             NSString *iconResource,
                                             MGNotificationTone tone,
                                             NSDate *date,
                                             NSString *accountPK) {
    NSString *trimmedTitle = [title ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmedTitle.length == 0 || !date)
        return nil;
    return @{
        kMGNotificationHistoryIdentifierKey : identifier ?: @"",
        kMGNotificationHistoryTitleKey : trimmedTitle,
        kMGNotificationHistorySubtitleKey : subtitle ?: @"",
        kMGNotificationHistoryIconKey : iconResource ?: @"",
        kMGNotificationHistoryToneKey : @(tone),
        kMGNotificationHistoryDateKey : @(date.timeIntervalSince1970),
        kMGNotificationHistoryAccountKey : accountPK ?: @"",
    };
}

NSArray<NSDictionary *> *MGNotificationHistoryAppending(NSArray<NSDictionary *> *entries, NSDictionary *entry, NSUInteger limit) {
    NSMutableArray<NSDictionary *> *result = [entries ?: @[] mutableCopy];
    if (entry)
        [result addObject:entry];
    if (limit > 0 && result.count > limit)
        [result removeObjectsInRange:NSMakeRange(0, result.count - limit)];
    return result;
}

#pragma mark - Storage (history queue only)

static void MGNotificationHistoryLoadLocked(void) {
    if (sMGHistoryLoaded)
        return;
    sMGHistoryLoaded = YES;
    sMGHistoryEntries = [NSMutableArray array];
    NSData *data = [NSData dataWithContentsOfFile:MGNotificationHistoryFilePath()];
    if (!data)
        return;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSArray.class])
        return;
    for (id entry in (NSArray *)json) {
        if ([entry isKindOfClass:NSDictionary.class] && [entry[kMGNotificationHistoryTitleKey] isKindOfClass:NSString.class])
            [sMGHistoryEntries addObject:entry];
    }
    if (sMGHistoryEntries.count > kMGNotificationHistoryLimit)
        [sMGHistoryEntries removeObjectsInRange:NSMakeRange(0, sMGHistoryEntries.count - kMGNotificationHistoryLimit)];
}

static void MGNotificationHistoryWriteLocked(void) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:sMGHistoryEntries ?: @[] options:0 error:nil];
    if (data)
        [data writeToFile:MGNotificationHistoryFilePath() atomically:YES];
}

static void MGNotificationHistoryScheduleWriteLocked(void) {
    if (sMGHistoryWriteScheduled)
        return;
    sMGHistoryWriteScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGNotificationHistoryWriteDelay * NSEC_PER_SEC)), MGNotificationHistoryQueue(), ^{
        sMGHistoryWriteScheduled = NO;
        MGNotificationHistoryWriteLocked();
    });
}

static void MGNotificationHistoryPostChange(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:kMGNotificationHistoryDidChangeNotification object:nil];
    });
}

static BOOL MGNotificationHistoryScopedToAccount(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:kMGPrefPerAccountSettings];
}

#pragma mark - Public

void MGNotificationHistoryRecord(NSString *identifier, NSString *title, NSString *subtitle, NSString *iconResource, MGNotificationTone tone) {
    if (![MGUtils getBoolPref:kMGNotificationHistoryEnabledKey])
        return;
    // Nothing naming a protected account is kept, even where the live toast showed.
    if (MGTextMentionsProtectedAccount(title) || MGTextMentionsProtectedAccount(subtitle))
        return;
    NSDictionary *entry = MGNotificationHistoryMakeEntry(identifier, title, subtitle, iconResource, tone, [NSDate date],
                                                         MGAccountManager.currentAccountPK);
    if (!entry)
        return;
    dispatch_async(MGNotificationHistoryQueue(), ^{
        MGNotificationHistoryLoadLocked();
        sMGHistoryEntries = [MGNotificationHistoryAppending(sMGHistoryEntries, entry, kMGNotificationHistoryLimit) mutableCopy];
        MGNotificationHistoryScheduleWriteLocked();
        MGNotificationHistoryPostChange();
    });
}

NSArray<NSDictionary *> *MGNotificationHistoryEntries(void) {
    BOOL scoped = MGNotificationHistoryScopedToAccount();
    NSString *account = MGAccountManager.currentAccountPK ?: @"";
    __block NSArray<NSDictionary *> *result = @[];
    dispatch_sync(MGNotificationHistoryQueue(), ^{
        MGNotificationHistoryLoadLocked();
        NSMutableArray<NSDictionary *> *newestFirst = [NSMutableArray arrayWithCapacity:sMGHistoryEntries.count];
        for (NSDictionary *entry in sMGHistoryEntries.reverseObjectEnumerator) {
            if (scoped && ![entry[kMGNotificationHistoryAccountKey] isEqual:account])
                continue;
            [newestFirst addObject:entry];
        }
        result = newestFirst;
    });
    return result;
}

void MGNotificationHistoryClear(void) {
    BOOL scoped = MGNotificationHistoryScopedToAccount();
    NSString *account = MGAccountManager.currentAccountPK ?: @"";
    dispatch_async(MGNotificationHistoryQueue(), ^{
        MGNotificationHistoryLoadLocked();
        if (scoped) {
            NSIndexSet *keep = [sMGHistoryEntries indexesOfObjectsPassingTest:^BOOL(NSDictionary *entry, __unused NSUInteger idx, __unused BOOL *stop) {
                return ![entry[kMGNotificationHistoryAccountKey] isEqual:account];
            }];
            sMGHistoryEntries = [[sMGHistoryEntries objectsAtIndexes:keep] mutableCopy];
        } else {
            [sMGHistoryEntries removeAllObjects];
        }
        MGNotificationHistoryWriteLocked();
        MGNotificationHistoryPostChange();
    });
}
