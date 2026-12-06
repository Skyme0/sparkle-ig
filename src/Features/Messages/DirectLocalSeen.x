#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <UIKit/UIKit.h>

#import "../../Shared/Messages/MGDirectLocalSeen.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Utils.h"
#import "DirectLocalSeen.h"

// Keep Seen Locally for chats. Manually Mark Seen keeps blocking the receipt;
// this file only makes a chat read on this device, by answering Instagram's own
// read state from the MGDirectLocalSeen record:
//   - IGDirectPublishedThread isUnread.
//   - IGDirectThreadMetadata lastSeenMessageIdsForUserIds: the account's own entry
//     is "read up to this message". Pointing it at the newest message makes
//     Instagram build the inbox row as read itself (snippet, dot and fonts).
// The metadata does not know its chat, so IGDirectPublishedThread metadata tags it
// with the chat, the account and the chat's newest messages. After a sync, the
// updated chats are fetched again so their metadata is tagged before the inbox
// rebuilds the rows.
//
// A chat counts as read while it is open and the app is in the foreground, the
// same moment Instagram would have sent the receipt.

static const void *kMGDirectLocalSeenTagKey = &kMGDirectLocalSeenTagKey;
static const void *kMGDirectLocalSeenScanKey = &kMGDirectLocalSeenScanKey;
static const void *kMGDirectLocalSeenFakeKey = &kMGDirectLocalSeenFakeKey;

static NSMapTable<NSString *, id> *MGDirectLocalSeenThreads = nil;
static NSLock *MGDirectLocalSeenThreadsLock = nil;
static BOOL MGDirectLocalSeenAppActive = YES;

// The newest messages of one thread version.
@interface MGDirectLocalSeenScan : NSObject
@property (nonatomic, copy) NSString *accountPK;
@property (nonatomic, strong) NSDate *incomingDate;
@property (nonatomic, copy) NSString *incomingId;
@property (nonatomic, strong) NSDate *anyDate;
@property (nonatomic, copy) NSString *anyId;
@end

@implementation MGDirectLocalSeenScan
@end

// What the metadata getter needs to know about the thread it belongs to.
@interface MGDirectLocalSeenTag : NSObject
@property (nonatomic, copy) NSString *threadId;
@property (nonatomic, copy) NSString *accountPK;
// The chat's latest activity: the snippet message, else the inbox sort date.
@property (nonatomic, strong) NSDate *latestDate;
@property (nonatomic, strong) MGDirectLocalSeenScan *scan;
@end

@implementation MGDirectLocalSeenTag
@end

static void MGDirectLocalSeenLogOnce(MGDirectLocalSeenTag *tag, NSString *event, NSDate *local);

static id MGDirectLocalSeenValue(id target, NSString *selectorName, const char *ivarName) {
    if (!target)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    @try {
        if ([target respondsToSelector:selector])
            return ((id (*)(id, SEL))objc_msgSend)(target, selector);
        if (ivarName)
            return [MGUtils getIvarForObj:target name:ivarName];
    } @catch (__unused id exception) {
    }
    return nil;
}

static NSString *MGDirectLocalSeenString(id target, NSString *selectorName, const char *ivarName) {
    id value = MGDirectLocalSeenValue(target, selectorName, ivarName);
    if ([value isKindOfClass:NSNumber.class])
        value = [value stringValue];
    return [value isKindOfClass:NSString.class] && [value length] > 0 ? value : nil;
}

static NSDate *MGDirectLocalSeenDateValue(id target, NSString *selectorName, const char *ivarName) {
    id date = MGDirectLocalSeenValue(target, selectorName, ivarName);
    return [date isKindOfClass:NSDate.class] ? date : nil;
}

static NSDate *MGDirectLocalSeenLater(NSDate *a, NSDate *b) {
    if (!a)
        return b;
    if (!b)
        return a;
    return [a compare:b] == NSOrderedDescending ? a : b;
}

static NSDate *MGDirectLocalSeenThreadLatestDate(id thread) {
    id message = [MGUtils getIvarForObj:thread name:"_latestMessageEligibleForInboxSnippet"];
    NSDate *date = MGDirectLocalSeenDateValue(MGDirectLocalSeenValue(message, @"metadata", "_metadata"), @"serverTimestamp", "_serverTimestamp");
    return date ?: MGDirectLocalSeenDateValue(thread, @"primarySortingDate", "_primarySortingDate");
}

static id MGDirectLocalSeenThreadMessages(id thread) {
    for (NSString *name in @[ @"publishedMessagesInCurrentThreadRange", @"allMessages", @"messages" ]) {
        id messages = MGDirectLocalSeenValue(thread, name, NULL);
        if ([messages conformsToProtocol:@protocol(NSFastEnumeration)])
            return messages;
    }
    return nil;
}

// Newest incoming message and newest message of any sender. Thread versions share
// their message collections, so the result is kept on the collection.
static MGDirectLocalSeenScan *MGDirectLocalSeenScanThread(id thread, NSString *accountPK) {
    id messages = MGDirectLocalSeenThreadMessages(thread);
    if (!messages)
        return nil;
    MGDirectLocalSeenScan *scan = objc_getAssociatedObject(messages, kMGDirectLocalSeenScanKey);
    if (scan && [scan.accountPK isEqualToString:accountPK])
        return scan;

    scan = [MGDirectLocalSeenScan new];
    scan.accountPK = accountPK;
    @try {
        for (id message in (id<NSFastEnumeration>)messages) {
            id metadata = MGDirectLocalSeenValue(message, @"metadata", "_metadata");
            NSDate *date = MGDirectLocalSeenDateValue(metadata, @"serverTimestamp", "_serverTimestamp");
            NSString *messageId = MGDirectLocalSeenString(metadata, @"serverId", "_serverId") ?: MGDirectLocalSeenString(metadata, @"messageId", "_messageId");
            if (!date || !messageId)
                continue;
            if (!scan.anyDate || [date compare:scan.anyDate] == NSOrderedDescending) {
                scan.anyDate = date;
                scan.anyId = messageId;
            }
            NSString *sender = MGDirectLocalSeenString(metadata, @"senderPk", "_senderPk");
            if (sender && ![sender isEqualToString:accountPK] && (!scan.incomingDate || [date compare:scan.incomingDate] == NSOrderedDescending)) {
                scan.incomingDate = date;
                scan.incomingId = messageId;
            }
        }
    } @catch (__unused id exception) {
        return nil;
    }
    objc_setAssociatedObject(messages, kMGDirectLocalSeenScanKey, scan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return scan;
}

// Both sides of a chat between two accounts on this device share its thread id,
// and every signed-in account keeps its own copy of the chat. So a chat is always
// looked up and treated as open together with its account.
static NSString *MGDirectLocalSeenThreadKey(NSString *accountPK, NSString *threadId) {
    if (accountPK.length == 0 || threadId.length == 0)
        return nil;
    return [NSString stringWithFormat:@"%@|%@", accountPK, threadId];
}

static void MGDirectLocalSeenRememberThread(NSString *accountPK, NSString *threadId, id thread) {
    NSString *key = MGDirectLocalSeenThreadKey(accountPK, threadId);
    if (!key || !thread)
        return;
    [MGDirectLocalSeenThreadsLock lock];
    [MGDirectLocalSeenThreads setObject:thread forKey:key];
    [MGDirectLocalSeenThreadsLock unlock];
}

static id MGDirectLocalSeenRememberedThread(NSString *accountPK, NSString *threadId) {
    NSString *key = MGDirectLocalSeenThreadKey(accountPK, threadId);
    if (!key)
        return nil;
    [MGDirectLocalSeenThreadsLock lock];
    id thread = [MGDirectLocalSeenThreads objectForKey:key];
    [MGDirectLocalSeenThreadsLock unlock];
    return thread;
}

// Open on screen for this account. The other account's copy of the same chat
// keeps syncing in the background and must not be read along with it.
static BOOL MGDirectLocalSeenThreadIsOpen(NSString *accountPK, NSString *threadId) {
    if (!MGDirectLocalSeenAppActive || threadId.length == 0 || accountPK.length == 0)
        return NO;
    return [MGDirectActiveThreadContext().threadId isEqualToString:threadId] && [[MGUtils currentUserPK] isEqualToString:accountPK];
}

// Everything the open chat shows has been read.
static NSDate *MGDirectLocalSeenReadUpTo(MGDirectLocalSeenTag *tag) {
    return MGDirectLocalSeenLater(tag.latestDate, MGDirectLocalSeenLater(tag.scan.anyDate, tag.scan.incomingDate));
}

// Ties the metadata to its thread. Records the chat as read while it is open.
static MGDirectLocalSeenTag *MGDirectLocalSeenTagThread(id thread) {
    NSString *threadId = MGDirectLocalSeenString(thread, @"threadId", "_threadId");
    NSString *accountPK = MGDirectLocalSeenString(thread, @"viewerId", "_viewerId");
    if (!threadId || !accountPK)
        return nil;

    MGDirectLocalSeenTag *tag = [MGDirectLocalSeenTag new];
    tag.threadId = threadId;
    tag.accountPK = accountPK;
    tag.latestDate = MGDirectLocalSeenThreadLatestDate(thread);
    tag.scan = MGDirectLocalSeenScanThread(thread, accountPK);

    id metadata = [MGUtils getIvarForObj:thread name:"_metadata"];
    if (metadata)
        objc_setAssociatedObject(metadata, kMGDirectLocalSeenTagKey, tag, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGDirectLocalSeenRememberThread(accountPK, threadId, thread);

    if (MGDirectLocalSeenThreadIsOpen(accountPK, threadId)) {
        NSDate *readUpTo = MGDirectLocalSeenReadUpTo(tag);
        if (readUpTo) {
            MGDirectLocalSeenLogOnce(tag, @"open thread read", readUpTo);
            MGDirectLocalSeenRecord(accountPK, threadId, readUpTo);
        }
    }
    return tag;
}

// One line per chat, newest message and outcome; the getters run for every row.
static void MGDirectLocalSeenLogOnce(MGDirectLocalSeenTag *tag, NSString *event, NSDate *local) {
    static NSMutableSet<NSString *> *logged;
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        logged = [NSMutableSet set];
        lock = [NSLock new];
    });
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@|%@", event, tag.accountPK, tag.threadId, tag.scan.anyId, local];
    [lock lock];
    BOOL fresh = ![logged containsObject:key];
    if (fresh)
        [logged addObject:key];
    [lock unlock];
    if (!fresh)
        return;
    MGLog(@"Messages", @"[MartyGram LocalSeen] %@ thread=%@ account=%@ latest=%@ incoming=%@ any=%@ (%@) local=%@", event, tag.threadId, tag.accountPK, tag.latestDate,
           tag.scan.incomingDate, tag.scan.anyDate, tag.scan.anyId, local ?: MGDirectLocalSeenDate(tag.accountPK, tag.threadId));
}

// The local read time for a chat this feature applies to, or nil.
static NSDate *MGDirectLocalSeenLocalDate(MGDirectLocalSeenTag *tag) {
    if (!tag || !MGDirectLocalSeenAppliesToThreadId(tag.threadId) || MGDirectLocalSeenSuspended(tag.threadId))
        return nil;
    return MGDirectLocalSeenDate(tag.accountPK, tag.threadId);
}

// Same one second of slack as the record's timestamps, which lose precision.
static BOOL MGDirectLocalSeenDateCovered(NSDate *date, NSDate *local) {
    return date && local && date.timeIntervalSince1970 <= local.timeIntervalSince1970 + 1.0;
}

void MGDirectLocalSeenNoteThreadViewed(NSString *threadId) {
    if (!MGDirectLocalSeenEnabled())
        return;
    NSString *accountPK = [MGUtils currentUserPK];
    if (!MGDirectLocalSeenThreadIsOpen(accountPK, threadId)) {
        MGLog(@"Messages", @"[MartyGram LocalSeen] View ignored thread=%@ active=%@ appActive=%d", threadId, MGDirectActiveThreadContext().threadId, MGDirectLocalSeenAppActive);
        return;
    }
    id thread = MGDirectLocalSeenRememberedThread(accountPK, threadId);
    MGDirectLocalSeenTag *tag = thread ? MGDirectLocalSeenTagThread(thread) : nil;
    // A chat opened from a notification may not have been read from the cache yet:
    // everything up to now was read.
    NSDate *date = MGDirectLocalSeenReadUpTo(tag) ?: NSDate.date;
    MGDirectLocalSeenRecord(accountPK, threadId, date);
}

void MGDirectLocalSeenWillSendReceipt(NSString *threadId) {
    MGDirectLocalSeenSuspend(threadId);
}

void MGDirectLocalSeenDidSendReceipt(NSString *threadId) {
    NSString *accountPK = [MGUtils currentUserPK];
    id thread = MGDirectLocalSeenRememberedThread(accountPK, threadId);
    MGDirectLocalSeenTag *tag = thread ? MGDirectLocalSeenTagThread(thread) : nil;
    MGDirectLocalSeenRecordSent(accountPK, threadId, MGDirectLocalSeenReadUpTo(tag) ?: MGDirectLocalSeenDate(accountPK, threadId) ?: NSDate.date);
}

// The account's own entry as Instagram's server has it: the receipt state.
static void MGDirectLocalSeenSeedSent(MGDirectLocalSeenTag *tag, NSDictionary *lastSeen) {
    id mine = lastSeen[tag.accountPK];
    if (!mine || [objc_getAssociatedObject(mine, kMGDirectLocalSeenFakeKey) boolValue])
        return;
    NSDate *sent = MGDirectLocalSeenDateValue(mine, @"sentTimestamp", "_sentTimestamp");
    if (sent)
        MGDirectLocalSeenRecordSent(tag.accountPK, tag.threadId, sent);
}

static id MGDirectLocalSeenMakeLastSeen(id mine, NSString *messageId, NSDate *sentDate, NSDate *seenDate) {
    Class infoClass = NSClassFromString(@"IGDirectLastSeenMessageInfo");
    SEL initSelector = NSSelectorFromString(@"initWithMessageId:seenAtTimestamp:sentTimestamp:shhMessageSeenInfo:afterViewDisappearingMessageSeenInfo:");
    if (![infoClass instancesRespondToSelector:initSelector])
        return nil;
    id info = nil;
    @try {
        id shhInfo = MGDirectLocalSeenValue(mine, @"shhMessageSeenInfo", "_shhMessageSeenInfo");
        id disappearingInfo = MGDirectLocalSeenValue(mine, @"afterViewDisappearingMessageSeenInfo", "_afterViewDisappearingMessageSeenInfo");
        info = ((id (*)(id, SEL, id, id, id, id, id))objc_msgSend)([infoClass alloc], initSelector, messageId, seenDate, sentDate, shhInfo, disappearingInfo);
    } @catch (NSException *exception) {
        MGLog(@"Messages", @"[MartyGram LocalSeen] Building the read entry failed exception=%@", exception);
        return nil;
    }
    if (info)
        objc_setAssociatedObject(info, kMGDirectLocalSeenFakeKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return info;
}

// After a sync, fetch the updated chats again so their metadata is tagged and the
// server's receipt state is recorded before the inbox rebuilds their rows.
static void MGDirectLocalSeenRefreshThreads(id applicator, id updates) {
    if (!MGDirectLocalSeenEnabled() || ![updates conformsToProtocol:@protocol(NSFastEnumeration)])
        return;
    NSMutableOrderedSet<NSString *> *threadIds = [NSMutableOrderedSet orderedSet];
    @try {
        for (id update in (id<NSFastEnumeration>)updates) {
            NSString *threadId = MGDirectLocalSeenString(update, @"threadId", "_threadId");
            if (threadId)
                [threadIds addObject:threadId];
        }
    } @catch (__unused id exception) {
        return;
    }
    if (threadIds.count == 0)
        return;
    id cache = [MGUtils getIvarForObj:applicator name:"_cache"];
    SEL fetch = NSSelectorFromString(@"fetchThreadWithThreadId:completion:");
    if (![cache respondsToSelector:fetch])
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        for (NSString *threadId in threadIds) {
            ((void (*)(id, SEL, id, void (^)(id)))objc_msgSend)(cache, fetch, threadId, ^(id thread) {
                if (!thread)
                    return;
                MGDirectLocalSeenTag *tag = MGDirectLocalSeenTagThread(thread);
                id metadata = [MGUtils getIvarForObj:thread name:"_metadata"];
                NSDictionary *lastSeen = [MGUtils getIvarForObj:metadata name:"_lastSeenMessageIdsForUserIds"];
                if (tag && [lastSeen isKindOfClass:NSDictionary.class])
                    MGDirectLocalSeenSeedSent(tag, lastSeen);
            });
        }
    });
}

static void (*MGDirectLocalSeenOrigApplyUpdates)(id, SEL, id, id, id) = NULL;

static void MGDirectLocalSeenApplyUpdates(id self, SEL _cmd, id updates, id completion, id access) {
    MGDirectLocalSeenOrigApplyUpdates(self, _cmd, updates, completion, access);
    MGDirectLocalSeenRefreshThreads(self, updates);
}

%group MGDirectLocalSeenHooks

%hook IGDirectPublishedThread
- (BOOL)isUnread {
    BOOL unread = %orig;
    if (!unread || !MGDirectLocalSeenEnabled())
        return unread;
    MGDirectLocalSeenTag *tag = MGDirectLocalSeenTagThread(self);
    NSDate *local = MGDirectLocalSeenLocalDate(tag);
    BOOL covered = MGDirectLocalSeenDateCovered(tag.latestDate, local);
    MGDirectLocalSeenLogOnce(tag, covered ? @"isUnread covered" : @"isUnread kept", local);
    return !covered;
}

- (id)metadata {
    id metadata = %orig;
    if (metadata && MGDirectLocalSeenEnabled())
        MGDirectLocalSeenTagThread(self);
    return metadata;
}
%end

%hook IGDirectThreadMetadata
- (NSDictionary *)lastSeenMessageIdsForUserIds {
    NSDictionary *original = %orig;
    if (!MGDirectLocalSeenEnabled() || ![original isKindOfClass:NSDictionary.class])
        return original;
    MGDirectLocalSeenTag *tag = objc_getAssociatedObject(self, kMGDirectLocalSeenTagKey);
    if (!tag)
        return original;
    MGDirectLocalSeenSeedSent(tag, original);

    // Read on this device up to the newest incoming message: the own entry moves to
    // the newest message of the chat, unless the server's entry already covers it.
    NSDate *local = MGDirectLocalSeenLocalDate(tag);
    MGDirectLocalSeenScan *scan = tag.scan;
    if (!scan.incomingDate || scan.anyId.length == 0 || !MGDirectLocalSeenDateCovered(scan.incomingDate, local))
        return original;
    id mine = original[tag.accountPK];
    NSDate *sent = MGDirectLocalSeenDateValue(mine, @"sentTimestamp", "_sentTimestamp");
    if (sent && sent.timeIntervalSince1970 + 1.0 >= scan.anyDate.timeIntervalSince1970)
        return original;

    NSDictionary *cached = objc_getAssociatedObject(self, kMGDirectLocalSeenFakeKey);
    if ([MGDirectLocalSeenString(cached[tag.accountPK], @"messageId", "_messageId") isEqualToString:scan.anyId])
        return cached;

    id info = MGDirectLocalSeenMakeLastSeen(mine, scan.anyId, scan.anyDate, local);
    if (!info)
        return original;
    MGDirectLocalSeenLogOnce(tag, @"lastSeen replaced", local);
    NSMutableDictionary *result = [original mutableCopy];
    result[tag.accountPK] = info;
    cached = [result copy];
    objc_setAssociatedObject(self, kMGDirectLocalSeenFakeKey, cached, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return cached;
}
%end

%end

void MGInstallDirectLocalSeenHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class threadClass = NSClassFromString(@"IGDirectPublishedThread");
        Class metadataClass = NSClassFromString(@"IGDirectThreadMetadata");
        if (!threadClass || !metadataClass) {
            MGLog(@"Messages", @"[MartyGram LocalSeen] Not installed thread=%@ metadata=%@", threadClass, metadataClass);
            return;
        }

        MGDirectLocalSeenThreads = [NSMapTable strongToWeakObjectsMapTable];
        MGDirectLocalSeenThreadsLock = [NSLock new];
        MGDirectLocalSeenAppActive = UIApplication.sharedApplication.applicationState != UIApplicationStateBackground;
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            MGDirectLocalSeenAppActive = YES;
            // Reading resumed in the chat that was left open.
            NSString *threadId = MGDirectActiveThreadContext().threadId;
            if (threadId.length > 0)
                MGDirectLocalSeenNoteThreadViewed(threadId);
        }];
        [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            MGDirectLocalSeenAppActive = NO;
        }];

        %init(MGDirectLocalSeenHooks, IGDirectPublishedThread = threadClass, IGDirectThreadMetadata = metadataClass);

        Class applicatorClass = NSClassFromString(@"IGDirectCacheUpdatesApplicator");
        SEL applySelector = NSSelectorFromString(@"_applyThreadUpdates:completion:userAccess:");
        BOOL refreshHooked = applicatorClass && class_getInstanceMethod(applicatorClass, applySelector);
        if (refreshHooked)
            MSHookMessageEx(applicatorClass, applySelector, (IMP)MGDirectLocalSeenApplyUpdates, (IMP *)&MGDirectLocalSeenOrigApplyUpdates);
        MGLog(@"Messages", @"[MartyGram LocalSeen] Installed enabled=%d refresh=%d", MGDirectLocalSeenEnabled(), refreshHooked);
    });
}
