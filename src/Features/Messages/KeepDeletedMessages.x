#import "../../AssetUtils.h"
#import "MGStrings.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/Messages/MGDirectSeenContext.h"
#import "../../Shared/Messages/MGDirectUserResolver.h"
#import "../../Shared/Messages/MGPresenceTracking.h"
#import "../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "DeletedMessagesLog/MGDeletedMessagesCapture.h"
#import "DeletedMessagesLog/MGDeletedMessagesStorage.h"
#import "DeletedMessagesLog/MGDeletedMessagesViewController.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

// Keep deleted messages — blocks unsend removal only.
// Reason 0 = unsend, reason 2 = delete-for-you.
// Lighter version: no class-list scan, uses the known remove mutation processor.

#define MG_SENDER_MAP_MAX 3000
#define MG_CONTENT_MAP_MAX 2500
#define MG_PRESERVED_MAX 200
#define MG_UNSENT_TOAST_DEDUPE_MAX 200
#define MG_UNSENT_TOAST_DEDUPE_TTL 5.0
// Coalescing: collapse a burst of unsent toasts into one summary pill so a
// backlog sync after being away doesn't bombard the user with pills. We wait
// for a short quiet window (IDLE) after the last event, but never hold a pill
// longer than MAX after the first buffered event so a steady stream still
// resolves periodically.
#define MG_UNSENT_COALESCE_IDLE 0.8
#define MG_UNSENT_COALESCE_MAX 3.0
#define MG_PRESERVED_IDS_KEY @"MGPreservedMsgIdsByPk"
#define MG_PRESERVED_LEGACY_KEY @"MGPreservedMsgIds"
#define MG_PRESERVED_TAG 1399

static NSMutableDictionary<NSString *, NSDate *> *mgDeleteForYouKeys;
static NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *mgPreservedByPk;
static NSMutableDictionary<NSString *, NSString *> *mgSenderPkBySid;
static NSMutableDictionary<NSString *, NSString *> *mgSenderNameBySid;
static NSMutableDictionary<NSString *, NSString *> *mgContentClassBySid;
static NSMutableDictionary<NSString *, NSNumber *> *mgSentByOwnerBySid;
static NSMutableSet<NSString *> *mgPendingLocalSids;
static NSMutableDictionary<NSString *, NSDate *> *mgUnsentToastDedupe;
// Reaction unsend previews collected during a single _applyThreadUpdates pass,
// drained by new_applyUpdates to fire reaction toasts.
static NSMutableArray<NSDictionary *> *mgPendingReactionPreviews;
static char kMGPreservedIndicatorOwnMessageKey;
static char kMGPreservedIndicatorStyleKey;
// Per-cell reference to its live indicator badge (nil when none). Lets the hot
// layoutSubviews path skip the full re-evaluation for the common, non-preserved
// cell without a subtree viewWithTag: search or metadata resolution.
static char kMGPreservedIndicatorBadgeKey;

static void mgUpdateCellIndicator(id cell);

static inline BOOL mgKeepDeletedEnabled(void) { return [MGUtils getBoolPref:@"msgs_keep_deleted"]; }
static inline BOOL mgDeletedLogEnabled(void) { return [MGUtils getBoolPref:@"msgs_deleted_log"]; }
static inline BOOL mgIndicatorEnabled(void) { return mgKeepDeletedEnabled(); }
static inline BOOL mgReactionLogEnabled(void) { return [MGUtils getBoolPref:@"msgs_deleted_log_reactions"]; }

static BOOL mgThreadBlockedBySeenList(NSString *threadId) {
    if (![MGUtils getBoolPref:@"msgs_deleted_log_respect_seen_list"])
        return NO;
    if (threadId.length == 0)
        return NO;
    return MGDirectManualSeenListContainsThreadId(threadId, [MGUtils getBoolPref:@"msgs_manual_seen"]);
}

static id mgIvar(id obj, const char *name) {
    if (!obj || !name)
        return nil;
    Ivar iv = class_getInstanceVariable([obj class], name);
    if (!iv)
        return nil;
    @try {
        return object_getIvar(obj, iv);
    } @catch (__unused id e) {
        return nil;
    }
}

static void mgSetIvar(id obj, const char *name, id value) {
    if (!obj || !name)
        return;
    Ivar iv = class_getInstanceVariable([obj class], name);
    if (!iv)
        return;
    @try {
        object_setIvar(obj, iv, value);
    } @catch (__unused id e) {
    }
}

// First non-nil object ivar among several candidate names. IG 434 turned
// IGDirectMessageCell into a Swift class, so several ivars lost their `_`
// prefix and lazy-stored ones gained a `$__lazy_storage_$` prefix.
static id mgIvarAny(id obj, NSArray<NSString *> *names) {
    for (NSString *n in names) {
        id v = mgIvar(obj, n.UTF8String);
        if (v)
            return v;
    }
    return nil;
}

static double mgDoubleIvarAny(id obj, NSArray<NSString *> *names, double fallback) {
    if (!obj)
        return fallback;
    for (NSString *n in names) {
        Ivar iv = class_getInstanceVariable([obj class], n.UTF8String);
        if (!iv)
            continue;
        @try {
            ptrdiff_t off = ivar_getOffset(iv);
            return *(double *)((char *)(__bridge void *)obj + off);
        } @catch (__unused id e) {
        }
    }
    return fallback;
}

// IGDirectMessageCell is an Obj-C class up to ~433 and a Swift class from 434
// (runtime name mangled as `_TtC<n>IGDirectMessageCell<n>IGDirectMessageCell`).
static Class mgDirectMessageCellClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cls = NSClassFromString(@"IGDirectMessageCell");
        if (!cls)
            cls = NSClassFromString(@"_TtC19IGDirectMessageCell19IGDirectMessageCell");
    });
    return cls;
}

static long long mgIntegerIvar(id obj, const char *name, long long fallback) {
    if (!obj || !name)
        return fallback;
    Ivar iv = class_getInstanceVariable([obj class], name);
    if (!iv)
        return fallback;
    @try {
        ptrdiff_t off = ivar_getOffset(iv);
        return *(long long *)((char *)(__bridge void *)obj + off);
    } @catch (__unused id e) {
        return fallback;
    }
}

static NSString *mgStringValue(id value) {
    if ([value isKindOfClass:NSString.class])
        return [(NSString *)value length] ? value : nil;
    if ([value isKindOfClass:NSNumber.class])
        return [(NSNumber *)value stringValue];
    return nil;
}

static NSString *mgFirstStringIvar(id obj, const char **names, int count) {
    for (int i = 0; i < count; i++) {
        NSString *s = mgStringValue(mgIvar(obj, names[i]));
        if (s.length)
            return s;
    }
    return nil;
}

static NSString *mgServerIdFromKey(id key) {
    static const char *names[] = {"_messageServerId", "_serverId"};
    return mgFirstStringIvar(key, names, 2);
}

static NSString *mgServerIdFromMetadata(id meta) {
    static const char *names[] = {"_serverId", "_messageServerId"};
    NSString *sid = mgFirstStringIvar(meta, names, 2);
    if (sid.length)
        return sid;
    return mgServerIdFromKey(mgIvar(meta, "_key"));
}

static NSString *mgServerIdFromMessage(id message) {
    NSString *sid = mgServerIdFromMetadata(mgIvar(message, "_metadata"));
    if (sid.length)
        return sid;
    return mgServerIdFromMetadata(message);
}

static NSString *mgSenderPkFromMessage(id message) {
    id meta = mgIvar(message, "_metadata");
    NSString *pk = mgStringValue(mgIvar(meta, "_senderPk"));
    return pk.length ? pk : mgStringValue(mgIvar(message, "_senderPk"));
}

static void mgTrimMap(NSMutableDictionary *map, NSUInteger max) {
    if (map.count <= max)
        return;
    NSArray *keys = map.allKeys;
    NSUInteger removeCount = MAX((NSUInteger)1, keys.count / 10);
    for (NSUInteger i = 0; i < removeCount && i < keys.count; i++)
        [map removeObjectForKey:keys[i]];
}

static NSMutableDictionary<NSString *, NSString *> *mgSenderMap(void) {
    if (!mgSenderPkBySid)
        mgSenderPkBySid = NSMutableDictionary.dictionary;
    return mgSenderPkBySid;
}

static NSMutableDictionary<NSString *, NSString *> *mgSenderNameMap(void) {
    if (!mgSenderNameBySid)
        mgSenderNameBySid = NSMutableDictionary.dictionary;
    return mgSenderNameBySid;
}

static NSMutableDictionary<NSString *, NSString *> *mgContentMap(void) {
    if (!mgContentClassBySid)
        mgContentClassBySid = NSMutableDictionary.dictionary;
    return mgContentClassBySid;
}

static NSMutableDictionary<NSString *, NSNumber *> *mgSentByOwnerMap(void) {
    if (!mgSentByOwnerBySid)
        mgSentByOwnerBySid = NSMutableDictionary.dictionary;
    return mgSentByOwnerBySid;
}

static NSMutableSet<NSString *> *mgPendingLocalSet(void) {
    if (!mgPendingLocalSids)
        mgPendingLocalSids = NSMutableSet.set;
    return mgPendingLocalSids;
}

static void mgTrackSenderPk(NSString *sid, NSString *pk) {
    if (!sid.length || !pk.length)
        return;
    NSMutableDictionary *m = mgSenderMap();
    m[sid] = pk;
    mgTrimMap(m, MG_SENDER_MAP_MAX);
}

static void mgTrackSenderName(NSString *sid, NSString *name) {
    if (!sid.length || !name.length)
        return;
    NSMutableDictionary *m = mgSenderNameMap();
    m[sid] = name;
    mgTrimMap(m, MG_SENDER_MAP_MAX);
}

static void mgTrackContentClass(NSString *sid, NSString *cls) {
    if (!sid.length || !cls.length)
        return;
    NSMutableDictionary *m = mgContentMap();
    m[sid] = cls;
    mgTrimMap(m, MG_CONTENT_MAP_MAX);
}

static void mgTrackSentByOwner(NSString *sid, BOOL sentByOwner) {
    if (!sid.length)
        return;
    NSMutableDictionary *m = mgSentByOwnerMap();
    m[sid] = @(sentByOwner);
    mgTrimMap(m, MG_SENDER_MAP_MAX);
}

// Whether `sid` was sent by the account that owns the thread — i.e. a message
// the user unsent themselves. In IG a message's sender is its unsender, so
// these shouldn't fire an "unsent" toast. Returns NO when ownership is unknown
// so a genuine unsend by someone else still notifies.
static BOOL mgSidSentByOwner(NSString *sid, NSString *ownerPk) {
    if (!sid.length)
        return NO;
    NSNumber *flag = mgSentByOwnerMap()[sid];
    if (flag)
        return flag.boolValue;
    NSString *senderPk = mgSenderMap()[sid];
    return senderPk.length && ownerPk.length && [senderPk isEqualToString:ownerPk];
}

static BOOL mgIsReactionOrActionLog(NSString *sid) {
    NSString *cls = sid.length ? mgContentMap()[sid] : nil;
    if (!cls.length)
        return NO;
    return [cls localizedCaseInsensitiveContainsString:@"reaction"] || [cls localizedCaseInsensitiveContainsString:@"actionlog"];
}

static NSString *mgUserPKFromObject(id user) {
    return mgDirectUserResolverPKFromUser(user);
}

static NSString *mgOwningPkFromApplicator(id applicator) {
    return mgUserPKFromObject(mgIvar(applicator, "_user"));
}

static NSString *mgUsernameFromUserObject(id user) {
    if (!user)
        return nil;
    @try {
        id fc = mgIvar(user, "_fieldCache");
        if ([fc isKindOfClass:NSDictionary.class]) {
            NSString *un = mgStringValue(fc[@"username"]);
            if (un.length)
                return un;
        }
    } @catch (__unused id e) {
    }
    @
    try {
        NSString *un = mgStringValue([user valueForKey:@"username"]);
        if (un.length)
            return un;
    } @catch (__unused id e) {
    }
    return nil;
}

static NSString *mgOwnerUsernameFromApplicator(id applicator) {
    return mgUsernameFromUserObject(mgIvar(applicator, "_user"));
}

static NSString *mgCurrentUserPk(void) {
    @try {
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            id session = nil;
            @try {
                session = [w valueForKey:@"userSession"];
            } @catch (__unused id e) {
            }
            id user = nil;
            @try {
                user = [session valueForKey:@"user"];
            } @catch (__unused id e) {
            }
            NSString *pk = mgUserPKFromObject(user);
            if (pk.length)
                return pk;
        }
    } @catch (__unused id e) {
    }
    return nil;
}

static NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *mgPreservedStore(void) {
    if (mgPreservedByPk)
        return mgPreservedByPk;

    mgPreservedByPk = NSMutableDictionary.dictionary;
    NSDictionary *saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:MG_PRESERVED_IDS_KEY];

    if ([saved isKindOfClass:NSDictionary.class]) {
        for (NSString *pk in saved) {
            NSArray *arr = [saved[pk] isKindOfClass:NSArray.class] ? saved[pk] : nil;
            if (arr.count)
                mgPreservedByPk[pk] = [NSMutableSet setWithArray:arr];
        }
    }

    NSArray *legacy = [NSUserDefaults.standardUserDefaults arrayForKey:MG_PRESERVED_LEGACY_KEY];
    NSString *currentPk = legacy.count ? mgCurrentUserPk() : nil;

    if (legacy.count && currentPk.length) {
        NSMutableSet *bucket = mgPreservedByPk[currentPk] ?: NSMutableSet.set;
        [bucket addObjectsFromArray:legacy];
        mgPreservedByPk[currentPk] = bucket;
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MG_PRESERVED_LEGACY_KEY];
    }

    return mgPreservedByPk;
}

static NSMutableSet<NSString *> *mgBucketForPk(NSString *pk) {
    if (!pk.length)
        return nil;
    NSMutableDictionary *store = mgPreservedStore();
    NSMutableSet *bucket = store[pk];
    if (!bucket) {
        bucket = NSMutableSet.set;
        store[pk] = bucket;
    }
    return bucket;
}

NSMutableSet *mgGetPreservedIds(void) {
    NSString *pk = mgCurrentUserPk();
    return pk.length ? mgBucketForPk(pk) : NSMutableSet.set;
}

static void mgSavePreservedIds(void) {
    NSMutableDictionary *out = NSMutableDictionary.dictionary;

    for (NSString *pk in mgPreservedStore()) {
        NSMutableSet *set = mgPreservedByPk[pk];
        while (set.count > MG_PRESERVED_MAX)
            [set removeObject:set.anyObject];
        if (set.count)
            out[pk] = set.allObjects;
    }

    if (out.count)
        [NSUserDefaults.standardUserDefaults setObject:out forKey:MG_PRESERVED_IDS_KEY];
    else
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MG_PRESERVED_IDS_KEY];
}

void mgClearPreservedIds(void) {
    NSString *pk = mgCurrentUserPk();
    if (!pk.length)
        return;
    [mgPreservedStore() removeObjectForKey:pk];
    mgSavePreservedIds();
}

static void mgPruneDeleteForYouKeys(void) {
    if (!mgDeleteForYouKeys.count)
        return;
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-10.0];
    for (NSString *sid in mgDeleteForYouKeys.allKeys) {
        if ([mgDeleteForYouKeys[sid] compare:cutoff] == NSOrderedAscending)
            [mgDeleteForYouKeys removeObjectForKey:sid];
    }
}

static void mgCaptureMessage(id message) {
    NSString *sid = mgServerIdFromMessage(message);
    if (!sid.length)
        return;

    NSString *pk = mgSenderPkFromMessage(message);
    if (pk.length) {
        mgTrackSenderPk(sid, pk);
        // Learn the protected account's pk from its own outgoing messages, so a
        // later unsend of one of them (which arrives with only a pk) is
        // recognized and allowed to actually delete.
        MGRegisterProtectedAccountIdentity(pk, MGUsernameFromMediaObject(message));
    }

    mgTrackContentClass(sid, NSStringFromClass([message class]));
}

static void mgCaptureMessagesFromUpdate(id update, NSString *ownerPk, NSString *threadId, MGDMCandidateMode candidateMode) {
    NSArray *inserts = mgIvar(update, "_insertMessages");
    if ([inserts isKindOfClass:NSArray.class]) {
        for (id m in inserts) {
            mgCaptureMessage(m);
            mgDMCaptureNoteInsert(m, ownerPk, threadId, candidateMode);
        }
    }

    NSArray *replaces = mgIvar(update, "_replaceMessages_messages");
    if ([replaces isKindOfClass:NSArray.class]) {
        for (id m in replaces) {
            mgCaptureMessage(m);
            mgDMCaptureNoteInsert(m, ownerPk, threadId, candidateMode);
        }
    }
}

static BOOL mgKeysContainPendingLocalSid(NSArray *keys) {
    NSMutableSet *pending = mgPendingLocalSet();

    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (sid.length && [pending containsObject:sid])
            return YES;
    }

    return NO;
}

static void mgRemovePendingSidsForKeys(NSArray *keys) {
    NSMutableSet *pending = mgPendingLocalSet();

    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (sid.length)
            [pending removeObject:sid];
    }
}

static BOOL mgKeysContainDeleteForYouSid(NSArray *keys) {
    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (sid.length && mgDeleteForYouKeys[sid])
            return YES;
    }
    return NO;
}

static void mgRemoveDeleteForYouSids(NSArray *keys) {
    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (sid.length)
            [mgDeleteForYouKeys removeObjectForKey:sid];
    }
}

static void mgTrackDeleteForYouKeys(NSArray *keys) {
    if (!mgDeleteForYouKeys)
        mgDeleteForYouKeys = NSMutableDictionary.dictionary;
    NSDate *now = NSDate.date;

    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (sid.length)
            mgDeleteForYouKeys[sid] = now;
    }
}

static BOOL mgReactionNotifyEnabled(void) {
    // Active, not enabled: Haptic Only still needs the reaction detected.
    return MGNotificationIsActive(kMGNotificationUnsentReaction);
}

// Resolve the message a reaction targeted, for a preview. Best-effort: the
// in-memory weak cache, then the applicator's per-thread state.
static id mgReactionTargetMessage(NSString *messageId, id applicator, NSString *threadId) {
    if (!messageId.length)
        return nil;
    @try {
        Ivar iv = class_getInstanceVariable([applicator class], "_cache");
        id cache = iv ? object_getIvar(applicator, iv) : nil;
        SEL sel = NSSelectorFromString(@"threadClientStateForThreadId:");
        if (cache && threadId.length && [cache respondsToSelector:sel]) {
            id state = ((id (*)(id, SEL, id))objc_msgSend)(cache, sel, threadId);
            if (state) {
                for (Class c = [state class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
                    Ivar di = class_getInstanceVariable(c, "_messagesByServerId");
                    if (!di)
                        continue;
                    id dict = object_getIvar(state, di);
                    if ([dict isKindOfClass:NSDictionary.class])
                        return ((NSDictionary *)dict)[messageId];
                    break;
                }
            }
        }
    } @catch (__unused id e) {
    }
    return nil;
}

// Examine one content mutation; if it is an "unreact by another user" event,
// capture + collect a toast preview. Returns YES when a reaction was handled.
static BOOL mgHandleReactionMutation(id mutation, NSString *messageId, NSString *ownerPk, NSString *threadId, id applicator) {
    if (!mutation)
        return NO;

    // Only "unreact by other" — `_unreact_reaction` is set when someone removes
    // a reaction they placed. `_unreactSelf_reaction` is the owner's own removal.
    id reaction = mgIvar(mutation, "_unreact_reaction");
    if (!reaction)
        return NO;

    NSString *reactorPk = mgStringValue(mgIvar(mutation, "_unreact_userPk"));
    if (!reactorPk.length)
        reactorPk = mgStringValue(mgIvar(reaction, "_userBasedReaction_userId"));
    // Skip the owner removing their own reaction.
    if (reactorPk.length && ownerPk.length && [reactorPk isEqualToString:ownerPk])
        return NO;
    if (reactorPk.length && [MGDeletedMessagesStorage isSenderBlocked:reactorPk ownerPK:ownerPk])
        return YES;
    // The protected account's removed reactions are never logged or announced.
    if (MGIsProtectedPK(reactorPk))
        return YES;

    BOOL logOn = mgReactionLogEnabled();
    BOOL notifyOn = mgReactionNotifyEnabled();
    if (!logOn && !notifyOn)
        return YES;

    id target = mgReactionTargetMessage(messageId, applicator, threadId);

    NSDictionary *info = nil;
    if (logOn) {
        info = mgDMCaptureNoteReactionUnsend(reaction, reactorPk, target, messageId, applicator, ownerPk, threadId);
    }
    if (notifyOn) {
        // Build a lightweight preview even when logging is off.
        NSMutableDictionary *preview = info ? [info mutableCopy] : [NSMutableDictionary dictionary];
        if (!preview[@"senderPk"] && reactorPk.length)
            preview[@"senderPk"] = reactorPk;
        if (!preview[@"emoji"]) {
            NSString *emoji = mgStringValue(mgIvar(reaction, "_userBasedReaction_emojiUnicode"));
            if (emoji.length)
                preview[@"emoji"] = emoji;
        }
        if (!preview[@"senderUsername"] && reactorPk.length) {
            NSString *uname = mgDirectUserResolverUsernameForPK(reactorPk);
            if (uname.length)
                preview[@"senderUsername"] = uname;
        }
        // When log capture is off, `info` is nil so the target message preview was
        // never resolved — do it here so the toast can show what was reacted to.
        if (![preview[@"targetPreview"] isKindOfClass:NSString.class] && messageId.length) {
            NSString *tp = mgDMCaptureReactionTargetPreview(messageId, applicator, threadId);
            if (tp.length)
                preview[@"targetPreview"] = tp;
        }
        if (preview.count) {
            if (!mgPendingReactionPreviews)
                mgPendingReactionPreviews = NSMutableArray.array;
            [mgPendingReactionPreviews addObject:preview.copy];
        }
    }
    return YES;
}

static void mgProcessReactionMutations(id update, NSString *ownerPk, NSString *threadId, id applicator) {
    if (!update)
        return;
    if (!mgReactionLogEnabled() && !mgReactionNotifyEnabled())
        return;

    // Single mutation.
    id singleMutation = mgIvar(update, "_mutateMessage_contentMutation");
    if (singleMutation) {
        NSString *mid = mgStringValue(mgIvar(update, "_mutateMessage_messageId"));
        mgHandleReactionMutation(singleMutation, mid, ownerPk, threadId, applicator);
    }

    // Multiple mutations — array of IGDirectMessageContentMutationPair (KVC).
    id multi = mgIvar(update, "_mutateMultipleMessages_contentMutations");
    if ([multi isKindOfClass:NSArray.class]) {
        for (id pair in (NSArray *)multi) {
            NSString *mid = nil;
            id mutation = nil;
            @try {
                mid = mgStringValue([pair valueForKey:@"messageId"]);
            } @catch (__unused id e) {
            }
            @
            try {
                mutation = [pair valueForKey:@"contentMutation"];
            } @catch (__unused id e) {
            }
            if (mutation)
                mgHandleReactionMutation(mutation, mid, ownerPk, threadId, applicator);
        }
    }
}

static BOOL mgProcessMessageUpdate(id update, NSString *ownerPk, NSString *threadId, id applicator, NSMutableSet<NSString *> *preserved, NSMutableSet<NSString *> *detected, NSMutableArray<NSDictionary *> *previews, BOOL loggingAllowed) {
    if (!update || !ownerPk.length)
        return NO;

    MGDMCandidateMode candidateMode = MGDMCandidateModeNone;
    if (loggingAllowed && mgDeletedLogEnabled())
        candidateMode = mgKeepDeletedEnabled() ? MGDMCandidateModeExpiringMediaOnly : MGDMCandidateModeAll;
    mgCaptureMessagesFromUpdate(update, ownerPk, threadId, candidateMode);
    if (loggingAllowed)
        mgProcessReactionMutations(update, ownerPk, threadId, applicator);

    NSArray *keys = mgIvar(update, "_removeMessages_messageKeys");
    if (![keys isKindOfClass:NSArray.class] || !keys.count)
        return NO;

    long long reason = mgIntegerIvar(update, "_removeMessages_reason", -1);

    if (reason == 2) {
        mgTrackDeleteForYouKeys(keys);
        return NO;
    }

    if (reason != 0)
        return NO;

    if (mgKeysContainPendingLocalSid(keys)) {
        mgRemovePendingSidsForKeys(keys);
        return NO;
    }

    if (mgKeysContainDeleteForYouSid(keys)) {
        mgRemoveDeleteForYouSids(keys);
        return NO;
    }

    NSMutableSet *bucket = mgBucketForPk(ownerPk);
    NSMutableArray *unsendKeys = NSMutableArray.array;
    BOOL keepOn = mgKeepDeletedEnabled();
    BOOL logOn = loggingAllowed && mgDeletedLogEnabled();
    BOOL didPreserve = NO;

    for (id key in keys) {
        NSString *sid = mgServerIdFromKey(key);
        if (!sid.length)
            continue;
        // Reaction removals also arrive here as an actionlog message-key removal.
        // They're handled separately by the reaction-mutation path, so never let
        // them flow into the message-unsend pipeline (else they double-notify as
        // "unsent a message" alongside the reaction toast).
        if (mgIsReactionOrActionLog(sid))
            continue;
        NSString *senderPk = mgSenderMap()[sid];
        if (senderPk.length && [MGDeletedMessagesStorage isSenderBlocked:senderPk ownerPK:ownerPk])
            continue;
        // A protected account's unsend is always honored: never preserve, log,
        // or block the removal of a message they sent, regardless of the
        // Keep/Log settings. Let it flow through to IG's own removal untouched.
        if (MGIsProtectedPK(senderPk))
            continue;
        if (senderPk.length)
            mgTrackSentByOwner(sid, [senderPk isEqualToString:ownerPk]);

        if (keepOn) {
            if (bucket)
                [bucket addObject:sid];
            [preserved addObject:sid];
            didPreserve = YES;
        }
        if (loggingAllowed)
            [detected addObject:sid];
        [unsendKeys addObject:key];
    }

    if (!unsendKeys.count)
        return NO;

    if (loggingAllowed && previews) {
        // The user's own unsends never show a toast, so don't resolve them.
        NSMutableArray *previewKeys = NSMutableArray.array;
        for (id key in unsendKeys) {
            if (!mgSidSentByOwner(mgServerIdFromKey(key), ownerPk))
                [previewKeys addObject:key];
        }
        mgDMCaptureQueuePreviewMetadataForKeys(previewKeys, applicator, ownerPk, threadId, previews);
    }
    if (logOn)
        mgDMCaptureNoteRemoveKeys(unsendKeys, applicator, ownerPk, threadId);
    if (keepOn && didPreserve)
        mgSetIvar(update, "_removeMessages_messageKeys", nil);

    return keepOn && didPreserve;
}

static id mgMessageUpdateFromThreadUpdate(id threadUpdate) {
    id msg = mgIvar(threadUpdate, "_messageUpdate");
    if (msg)
        return msg;

    @try {
        msg = [threadUpdate valueForKey:@"messageUpdate"];
        if (msg)
            return msg;
    } @catch (__unused id e) {
    }

    return nil;
}

static NSString *mgThreadIdFromCacheUpdate(id cacheUpdate) {
    NSString *tid = nil;

    @try {
        tid = mgStringValue([cacheUpdate valueForKey:@"threadId"]);
        if (tid.length)
            return tid;
    } @catch (__unused id e) {
    }

    tid = mgStringValue(mgIvar(cacheUpdate, "_threadId"));
    if (tid.length)
        return tid;

    id threadUpdate = mgIvar(cacheUpdate, "_threadUpdate");
    tid = mgStringValue(mgIvar(threadUpdate, "_removeThread_threadId"));

    return tid;
}

static NSArray *mgThreadUpdatesFromCacheUpdate(id cacheUpdate) {
    @try {
        id updates = [cacheUpdate valueForKey:@"threadUpdates"];
        if ([updates isKindOfClass:NSArray.class])
            return updates;
    } @catch (__unused id e) {
    }

    id single = mgIvar(cacheUpdate, "_threadUpdate");
    return single ? @[ single ] : nil;
}

static NSSet<NSString *> *mgProcessCacheUpdate(id cacheUpdate, NSString *ownerPk, id applicator, NSMutableSet<NSString *> *detected, NSMutableArray<NSDictionary *> *previews) {
    NSMutableSet *preserved = NSMutableSet.set;
    NSString *threadId = mgThreadIdFromCacheUpdate(cacheUpdate);

    if (!cacheUpdate || !threadId.length)
        return preserved;
    BOOL loggingAllowed = !mgThreadBlockedBySeenList(threadId);

    if (!mgDeleteForYouKeys)
        mgDeleteForYouKeys = NSMutableDictionary.dictionary;
    mgPruneDeleteForYouKeys();

    NSArray *threadUpdates = mgThreadUpdatesFromCacheUpdate(cacheUpdate);
    if (![threadUpdates isKindOfClass:NSArray.class])
        return preserved;

    for (id tu in threadUpdates) {
        id msgUpdate = mgMessageUpdateFromThreadUpdate(tu);
        if (msgUpdate)
            mgProcessMessageUpdate(msgUpdate, ownerPk, threadId, applicator, preserved, detected, previews, loggingAllowed);
    }

    return preserved;
}

static NSString *mgUnsentText(NSString *sender, NSString *deleter) {
    if (sender.length && deleter.length) {
        return [sender isEqualToString:deleter]
                   ? [NSString stringWithFormat:MGL(@"MESSAGE_UNSENT_SENDER_FORMAT"), sender]
                   : [NSString stringWithFormat:MGL(@"MESSAGE_UNSENT_FROM_FORMAT"), deleter, sender];
    }
    if (sender.length)
        return [NSString stringWithFormat:MGL(@"MESSAGE_UNSENT_PASSIVE_FORMAT"), sender];
    if (deleter.length)
        return [NSString stringWithFormat:MGL(@"MESSAGE_UNSENT_SENDER_FORMAT"), deleter];
    return MGL(@"MESSAGE_UNSENT_ANONYMOUS");
}

static NSString *mgNotificationKindPhrase(MGDeletedMessageKind kind) {
    switch (kind) {
    case MGDeletedMessageKindPhoto:
        return @"photo";
    case MGDeletedMessageKindVideo:
        return @"video";
    case MGDeletedMessageKindVoice:
        return MGL(@"MESSAGES_KEEP_DELETED_MESSAGES_VOICE_MESSAGE");
    case MGDeletedMessageKindGif:
        return @"GIF";
    case MGDeletedMessageKindSticker:
        return @"sticker";
    case MGDeletedMessageKindShare:
        return @"share";
    case MGDeletedMessageKindLink:
        return @"link";
    case MGDeletedMessageKindAudioShare:
        return @"music share";
    case MGDeletedMessageKindText:
    case MGDeletedMessageKindUnknown:
    case MGDeletedMessageKindOther:
    default:
        return @"message";
    }
}

static NSString *mgTrimmedSingleLinePreview(NSString *text) {
    if (![text isKindOfClass:NSString.class])
        return nil;
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length)
        return nil;
    trimmed = [trimmed stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    while ([trimmed containsString:@"  "])
        trimmed = [trimmed stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    if (trimmed.length > 120)
        trimmed = [[trimmed substringToIndex:117] stringByAppendingString:@"..."];
    return trimmed;
}

static NSString *mgDisplayNameForPreview(NSDictionary *preview, NSString *fallback) {
    NSString *username = [preview[@"senderUsername"] isKindOfClass:NSString.class] ? preview[@"senderUsername"] : nil;
    if (username.length)
        return [username hasPrefix:@"@"] ? username : [@"@" stringByAppendingString:username];
    NSString *fullName = [preview[@"senderFullName"] isKindOfClass:NSString.class] ? preview[@"senderFullName"] : nil;
    if (fullName.length)
        return fullName;
    return fallback.length ? fallback : MGL(@"MESSAGE_SENDER_UNKNOWN");
}

static NSString *mgUnsentToastDedupeComponent(NSString *value) {
    if (![value isKindOfClass:NSString.class])
        return @"";
    NSString *trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length)
        return @"";
    trimmed = [trimmed lowercaseString];
    if (trimmed.length > 160)
        trimmed = [trimmed substringToIndex:160];
    return trimmed;
}

static NSArray<NSString *> *mgUnsentToastDedupeKeys(NSDictionary *preview, NSString *fallbackSid, NSString *sender, MGDeletedMessageKind kind, NSString *text) {
    NSMutableArray<NSString *> *keys = NSMutableArray.array;
    NSString *messageId = [preview[@"messageId"] isKindOfClass:NSString.class] ? preview[@"messageId"] : nil;
    if (!messageId.length)
        messageId = fallbackSid;
    NSString *threadId = [preview[@"threadId"] isKindOfClass:NSString.class] ? preview[@"threadId"] : nil;
    if (messageId.length) {
        NSString *cleanMessageId = mgUnsentToastDedupeComponent(messageId);
        [keys addObject:[NSString stringWithFormat:@"id|%@", cleanMessageId]];
        if (threadId.length) {
            [keys addObject:[NSString stringWithFormat:@"idthread|%@|%@", mgUnsentToastDedupeComponent(threadId), cleanMessageId]];
        }
        return keys;
    }
    [keys addObject:[NSString stringWithFormat:@"fallback|%ld|%@|%@",
                                               (long)kind,
                                               mgUnsentToastDedupeComponent(sender),
                                               mgUnsentToastDedupeComponent(text)]];
    return keys;
}

static BOOL mgShouldShowUnsentToast(NSArray<NSString *> *dedupeKeys) {
    if (!dedupeKeys.count)
        return YES;
    if (!mgUnsentToastDedupe)
        mgUnsentToastDedupe = NSMutableDictionary.dictionary;

    NSDate *now = NSDate.date;
    for (NSString *key in [mgUnsentToastDedupe.allKeys copy]) {
        NSDate *date = mgUnsentToastDedupe[key];
        if (![date isKindOfClass:NSDate.class] || [now timeIntervalSinceDate:date] > MG_UNSENT_TOAST_DEDUPE_TTL) {
            [mgUnsentToastDedupe removeObjectForKey:key];
        }
    }

    for (NSString *dedupeKey in dedupeKeys) {
        NSDate *existing = mgUnsentToastDedupe[dedupeKey];
        if ([existing isKindOfClass:NSDate.class] && [now timeIntervalSinceDate:existing] <= MG_UNSENT_TOAST_DEDUPE_TTL) {
            return NO;
        }
    }

    while (mgUnsentToastDedupe.count >= MG_UNSENT_TOAST_DEDUPE_MAX) {
        NSString *oldestKey = nil;
        NSDate *oldestDate = nil;
        for (NSString *key in mgUnsentToastDedupe) {
            NSDate *date = mgUnsentToastDedupe[key];
            if (![date isKindOfClass:NSDate.class] || !oldestDate || [date compare:oldestDate] == NSOrderedAscending) {
                oldestDate = [date isKindOfClass:NSDate.class] ? date : nil;
                oldestKey = key;
            }
        }
        if (!oldestKey.length)
            break;
        [mgUnsentToastDedupe removeObjectForKey:oldestKey];
    }

    for (NSString *dedupeKey in dedupeKeys) {
        if (dedupeKey.length)
            mgUnsentToastDedupe[dedupeKey] = now;
    }
    return YES;
}

// Build a human-readable list of distinct senders, e.g. "@a", "@a & @b",
// "@a, @b & 2 others". Senders are passed in first-seen order.
static NSString *mgSenderSummary(NSArray<NSString *> *senders) {
    NSUInteger n = senders.count;
    if (n == 0)
        return nil;
    if (n == 1)
        return senders[0];
    if (n == 2)
        return [NSString stringWithFormat:MGL(@"SENDER_LIST_TWO_FORMAT"), senders[0], senders[1]];
    NSUInteger others = n - 2;
    return [NSString stringWithFormat:MGL(@"SENDER_LIST_MANY_FORMAT"),
                                      senders[0], senders[1], MGLP(@"COMMON_OTHER_COUNT", (NSInteger)others)];
}

// A debounce buffer that collapses a burst of unsent/reaction toasts into one
// summary pill. A single buffered event renders the full per-event pill; two or
// more collapse to a sender-aware summary. One batcher instance per identifier.
@interface MGUnsentToastBatcher : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *iconResource;
// Given the distinct senders (first-seen order) and total event count, returns
// @{ @"title": ..., @"subtitle": (optional) } for the collapsed summary pill.
@property (nonatomic, copy) NSDictionary * (^summaryBuilder)(NSArray<NSString *> *senders, NSUInteger count);
// Tap handler used for the collapsed summary pill (a burst spans threads, so it
// opens the whole log rather than one thread).
@property (nonatomic, copy) void (^summaryOnTap)(void);
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *entries;
@property (nonatomic, strong) NSTimer *flushTimer;
@property (nonatomic, strong) NSDate *firstEventDate;
- (void)addEntrySender:(NSString *)sender
                 title:(NSString *)title
              subtitle:(nullable NSString *)subtitle
                 onTap:(nullable void (^)(void))onTap;
@end

@implementation MGUnsentToastBatcher

- (instancetype)init {
    if ((self = [super init]))
        _entries = NSMutableArray.array;
    return self;
}

// Always called on the main thread (toasts are dispatched onto the main queue).
- (void)addEntrySender:(NSString *)sender
                 title:(NSString *)title
              subtitle:(NSString *)subtitle
                 onTap:(void (^)(void))onTap {
    NSMutableDictionary *entry = [@{
        @"sender" : sender.length ? sender : @"Someone",
        @"title" : title ?: @"",
        @"subtitle" : subtitle ?: @"",
    } mutableCopy];
    if (onTap)
        entry[@"onTap"] = [onTap copy];
    [self.entries addObject:entry];
    if (!self.firstEventDate)
        self.firstEventDate = NSDate.date;

    NSTimeInterval elapsed = -[self.firstEventDate timeIntervalSinceNow];
    NSTimeInterval remaining = MG_UNSENT_COALESCE_MAX - elapsed;
    [self.flushTimer invalidate];
    if (remaining <= 0) {
        [self flush];
        return;
    }
    NSTimeInterval interval = MIN((NSTimeInterval)MG_UNSENT_COALESCE_IDLE, remaining);
    __weak typeof(self) weakSelf = self;
    self.flushTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                      repeats:NO
                                                        block:^(__unused NSTimer *t) {
                                                            [weakSelf flush];
                                                        }];
}

- (void)flush {
    [self.flushTimer invalidate];
    self.flushTimer = nil;
    self.firstEventDate = nil;
    NSArray<NSDictionary *> *batch = [self.entries copy];
    [self.entries removeAllObjects];
    if (!batch.count)
        return;

    if (batch.count == 1) {
        NSDictionary *entry = batch.firstObject;
        NSString *subtitle = [entry[@"subtitle"] length] ? entry[@"subtitle"] : nil;
        MGNotifyTappable(self.identifier, entry[@"title"], subtitle, self.iconResource, MGNotificationToneInfo, entry[@"onTap"]);
        return;
    }

    NSMutableArray<NSString *> *senders = NSMutableArray.array;
    for (NSDictionary *entry in batch) {
        NSString *sender = entry[@"sender"];
        if (sender.length && ![senders containsObject:sender])
            [senders addObject:sender];
    }
    NSDictionary *summary = self.summaryBuilder(senders, batch.count);
    NSString *subtitle = [summary[@"subtitle"] length] ? summary[@"subtitle"] : nil;
    MGNotifyTappable(self.identifier, summary[@"title"], subtitle, self.iconResource, MGNotificationToneInfo, self.summaryOnTap);
}

@end

static MGUnsentToastBatcher *mgUnsentMessageBatcher(void) {
    static MGUnsentToastBatcher *batcher;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        batcher = [MGUnsentToastBatcher new];
        batcher.identifier = kMGNotificationUnsentMessage;
        batcher.iconResource = @"undo_filled";
        batcher.summaryOnTap = ^{
            [MGDeletedMessagesViewController presentFromViewController:nil];
        };
        batcher.summaryBuilder = ^NSDictionary *(NSArray<NSString *> *senders, NSUInteger count) {
            if (senders.count == 1) {
                return @{@"title" : [NSString stringWithFormat:MGL(@"BATCH_UNSENT_MESSAGES_FORMAT"), senders[0], (unsigned long)count]};
            }
            return @{
                @"title" : [NSString stringWithFormat:MGL(@"BATCH_UNSENT_COUNT_FORMAT"), (unsigned long)count],
                @"subtitle" : [NSString stringWithFormat:MGL(@"BATCH_FROM_SENDERS_FORMAT"), mgSenderSummary(senders) ?: @""],
            };
        };
    });
    return batcher;
}

static MGUnsentToastBatcher *mgUnsentReactionBatcher(void) {
    static MGUnsentToastBatcher *batcher;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        batcher = [MGUnsentToastBatcher new];
        batcher.identifier = kMGNotificationUnsentReaction;
        batcher.iconResource = @"reactions";
        batcher.summaryBuilder = ^NSDictionary *(NSArray<NSString *> *senders, NSUInteger count) {
            if (senders.count == 1) {
                return @{@"title" : [NSString stringWithFormat:MGL(@"MESSAGES_KEEP_DELETED_MESSAGES_VALUE_REMOVED_VALUE_REACTIONS_ACTION"), senders[0], (unsigned long)count]};
            }
            return @{
                @"title" : [NSString stringWithFormat:MGL(@"BATCH_REACTIONS_REMOVED_FORMAT"), (unsigned long)count],
                @"subtitle" : [NSString stringWithFormat:MGL(@"BATCH_FROM_SENDERS_FORMAT"), mgSenderSummary(senders) ?: @""],
            };
        };
    });
    return batcher;
}

static void mgShowUnsentToast(NSDictionary *preview, NSString *fallbackSender, NSString *fallbackSenderPk, NSString *fallbackThreadId, NSString *ownerAccount, NSString *fallbackSid) {
    NSString *sender = preview ? mgDisplayNameForPreview(preview, fallbackSender) : (fallbackSender.length ? fallbackSender : MGL(@"MESSAGE_SENDER_UNKNOWN"));
    MGDeletedMessageKind kind = [preview[@"kind"] isKindOfClass:NSNumber.class] ? (MGDeletedMessageKind)[preview[@"kind"] integerValue] : MGDeletedMessageKindUnknown;
    NSString *text = mgTrimmedSingleLinePreview(preview[@"previewText"] ?: preview[@"text"]);
    NSArray<NSString *> *dedupeKeys = mgUnsentToastDedupeKeys(preview, fallbackSid, sender, kind, text);
    if (!mgShouldShowUnsentToast(dedupeKeys))
        return;
    NSString *kindPhrase = mgNotificationKindPhrase(kind);
    // Name shared posts by their actual type (reel/post/story/...) in the toast too.
    if (kind == MGDeletedMessageKindShare) {
        NSString *subtype = [preview[@"shareSubtype"] isKindOfClass:NSString.class] ? preview[@"shareSubtype"] : nil;
        kindPhrase = [MGDeletedMessageShareSubtypeName(subtype) lowercaseString];
    }
    NSString *title = [NSString stringWithFormat:MGL(@"MESSAGE_UNSENT_KIND_FORMAT"), sender, kindPhrase];
    NSString *subtitle = text.length ? [NSString stringWithFormat:@"\"%@\"", text] : nil;
    if (ownerAccount.length) {
        subtitle = subtitle.length ? [NSString stringWithFormat:@"%@ • %@", title, subtitle] : title;
        title = ownerAccount;
    }

    // Tapping the pill opens this thread's deleted-messages log (like the eye-menu
    // action). Prefer the message's own thread/sender, falling back to the pass's.
    NSString *threadId = [preview[@"threadId"] isKindOfClass:NSString.class] ? preview[@"threadId"] : fallbackThreadId;
    NSString *senderPk = [preview[@"senderPk"] isKindOfClass:NSString.class] ? preview[@"senderPk"] : fallbackSenderPk;
    void (^onTap)(void) = (threadId.length || senderPk.length) ? ^{
        [MGDeletedMessagesViewController presentForThreadId:threadId senderPK:senderPk senderName:nil fromViewController:nil];
    }
                                                               : nil;
    [mgUnsentMessageBatcher() addEntrySender:sender title:title subtitle:subtitle onTap:onTap];
}

static void mgShowUnsentReactionToast(NSDictionary *preview, NSString *ownerAccount) {
    if (![preview isKindOfClass:NSDictionary.class])
        return;
    NSString *sender = mgDisplayNameForPreview(preview, MGL(@"MESSAGE_SENDER_UNKNOWN"));
    NSString *emoji = [preview[@"emoji"] isKindOfClass:NSString.class] ? preview[@"emoji"] : nil;
    NSString *targetPreview = mgTrimmedSingleLinePreview(preview[@"targetPreview"]);

    // Dedupe on sender + emoji + target so rapid duplicate deltas don't spam.
    NSString *dedupeKey = [NSString stringWithFormat:@"reaction|%@|%@|%@",
                                                     mgUnsentToastDedupeComponent(sender),
                                                     mgUnsentToastDedupeComponent(emoji),
                                                     mgUnsentToastDedupeComponent(targetPreview)];
    if (!mgShouldShowUnsentToast(@[ dedupeKey ]))
        return;

    NSString *title = emoji.length
                          ? [NSString stringWithFormat:MGL(@"MESSAGES_KEEP_DELETED_MESSAGES_VALUE_REMOVED_VALUE_REACTION_ACTION"), sender, emoji]
                          : [NSString stringWithFormat:MGL(@"MESSAGES_KEEP_DELETED_MESSAGES_VALUE_REMOVED_REACTION_ACTION"), sender];
    NSString *subtitle = targetPreview.length ? [NSString stringWithFormat:MGL(@"REACTION_CONTEXT_FORMAT"), targetPreview] : nil;
    if (ownerAccount.length) {
        subtitle = subtitle.length ? [NSString stringWithFormat:@"%@ • %@", title, subtitle] : title;
        title = ownerAccount;
    }
    [mgUnsentReactionBatcher() addEntrySender:sender title:title subtitle:subtitle onTap:nil];
}

static void mgRefreshVisibleCellIndicators(void) {
    if (!mgIndicatorEnabled())
        return;

    Class cellClass = mgDirectMessageCellClass();
    UIWindow *window = UIApplication.sharedApplication.keyWindow;
    if (!cellClass || !window)
        return;

    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];

    while (stack.count) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];

        if ([v isKindOfClass:cellClass]) {
            mgUpdateCellIndicator(v);
            continue;
        }

        for (UIView *sub in v.subviews)
            [stack addObject:sub];
    }
}

static void mgHandleApplyUpdates(id self, id updates, void (^invokeOriginal)(void)) {
    mgDirectUserResolverSetActiveApplicator(self);

    BOOL keepOn = mgKeepDeletedEnabled();
    BOOL logOn = mgDeletedLogEnabled();
    BOOL toastOn = MGNotificationIsActive(kMGNotificationUnsentMessage);
    BOOL reactionOn = mgReactionLogEnabled() || mgReactionNotifyEnabled();

    BOOL activityOn = MGPresenceNotificationsEnabled();
    if (!keepOn && !logOn && !toastOn && !reactionOn && !activityOn) {
        invokeOriginal();
        return;
    }

    NSString *ownerPk = mgOwningPkFromApplicator(self);
    if (logOn && ownerPk.length)
        mgDMCaptureRetryPendingRemovals(self, ownerPk);
    NSMutableSet *preserved = NSMutableSet.set;
    NSMutableSet *detected = NSMutableSet.set;
    // Filled on the capture queue; only read it from mgDMCaptureAfterQueuedWork.
    NSMutableArray<NSDictionary *> *previews = toastOn ? NSMutableArray.array : nil;

    // Reaction previews accumulate into a global during processing; reset so we
    // only fire toasts for this pass.
    mgPendingReactionPreviews = NSMutableArray.array;

    if (ownerPk.length && [updates isKindOfClass:NSArray.class]) {
        for (id update in (NSArray *)updates) {
            @autoreleasepool {
                NSSet *set = mgProcessCacheUpdate(update, ownerPk, self, detected, previews);
                if (set.count)
                    [preserved unionSet:set];
            }
        }
    }

    if (preserved.count)
        mgSavePreservedIds();

    invokeOriginal();
    if (activityOn && ownerPk.length)
        MGPresenceHandleDirectThreadUpdates(self, updates, ownerPk);
    if (logOn && ownerPk.length)
        mgDMCaptureRetryPendingRemovals(self, ownerPk);

    NSArray<NSDictionary *> *reactionPreviews = mgPendingReactionPreviews.count ? [mgPendingReactionPreviews copy] : nil;
    mgPendingReactionPreviews = nil;

    if (!preserved.count && !detected.count && !reactionPreviews.count)
        return;

    NSString *currentPk = mgCurrentUserPk();
    BOOL foreground = currentPk.length && [currentPk isEqualToString:ownerPk];
    NSString *ownerName = foreground ? nil : mgOwnerUsernameFromApplicator(self);

    NSString *toastSid = nil;
    for (NSString *d in detected) {
        if (mgSidSentByOwner(d, ownerPk))
            continue;
        toastSid = d;
        break;
    }
    NSString *toastSenderName = toastSid.length ? mgSenderNameMap()[toastSid] : nil;
    NSString *toastSenderPk = toastSid.length ? mgSenderMap()[toastSid] : nil;
    if (!toastSenderName.length && toastSenderPk.length) {
        toastSenderName = mgDirectUserResolverUsernameForPK(toastSenderPk);
        if (toastSenderName.length)
            mgTrackSenderName(toastSid, toastSenderName);
    }

    if (toastOn && detected.count) {
        mgDMCaptureAfterQueuedWork(^{
            NSArray<NSDictionary *> *resolvedPreviews = [previews copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                // Skip the user's own unsends: a self-unsend has the owner as its
                // sender and shouldn't notify. Preserve/log are unaffected.
                NSMutableArray<NSDictionary *> *toastPreviews = NSMutableArray.array;
                for (NSDictionary *preview in resolvedPreviews) {
                    NSString *psid = [preview[@"messageId"] isKindOfClass:NSString.class] ? preview[@"messageId"] : nil;
                    NSString *psender = [preview[@"senderPk"] isKindOfClass:NSString.class] ? preview[@"senderPk"] : nil;
                    BOOL ownUnsend = (psender.length && ownerPk.length && [psender isEqualToString:ownerPk]) || mgSidSentByOwner(psid, ownerPk);
                    if (!ownUnsend)
                        [toastPreviews addObject:preview];
                }
                if (toastPreviews.count) {
                    for (NSDictionary *preview in toastPreviews)
                        mgShowUnsentToast(preview, toastSenderName, toastSenderPk, nil, ownerName, toastSid);
                } else if (toastSid.length) {
                    mgShowUnsentToast(nil, toastSenderName, toastSenderPk, nil, ownerName, toastSid);
                }
            });
        });
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        if (foreground)
            mgRefreshVisibleCellIndicators();
        if (reactionPreviews.count) {
            for (NSDictionary *preview in reactionPreviews)
                mgShowUnsentReactionToast(preview, ownerName);
        }
    });
}

static void (*orig_applyUpdatesUserAccess)(id, SEL, id, id, id);
static void new_applyUpdatesUserAccess(id self, SEL _cmd, id updates, id completion, id userAccess) {
    mgHandleApplyUpdates(self, updates, ^{
        orig_applyUpdatesUserAccess(self, _cmd, updates, completion, userAccess);
    });
}

static void (*orig_applyUpdatesCompletion)(id, SEL, id, id);
static void new_applyUpdatesCompletion(id self, SEL _cmd, id updates, id completion) {
    mgHandleApplyUpdates(self, updates, ^{
        orig_applyUpdatesCompletion(self, _cmd, updates, completion);
    });
}

static void (*orig_applyUpdatesOnly)(id, SEL, id);
static void new_applyUpdatesOnly(id self, SEL _cmd, id updates) {
    mgHandleApplyUpdates(self, updates, ^{
        orig_applyUpdatesOnly(self, _cmd, updates);
    });
}

static void (*orig_removeMutationExecute)(id, SEL, id, id);
static void new_removeMutationExecute(id self, SEL _cmd, id handler, id pkg) {
    NSArray *keys = mgIvar(self, "_messageKeys");
    long long reason = mgIntegerIvar(self, "_reason", -1);

    if ([keys isKindOfClass:NSArray.class]) {
        if (reason == 2) {
            mgTrackDeleteForYouKeys(keys);
        } else if (reason != 0) {
            for (id key in keys) {
                NSString *sid = mgServerIdFromKey(key);
                if (sid.length)
                    [mgPendingLocalSet() addObject:sid];
            }
        }
    }

    orig_removeMutationExecute(self, _cmd, handler, pkg);
}

static NSString *mgCellServerId(id cell) {
    id vm = mgIvar(cell, "_viewModel");

    if (!vm && [cell respondsToSelector:@selector(viewModel)]) {
        @try {
            vm = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(viewModel));
        } @catch (__unused id e) {
        }
    }

    if (!vm)
        return nil;

    id meta = nil;
    SEL metaSel = NSSelectorFromString(@"messageMetadata");

    if ([vm respondsToSelector:metaSel]) {
        @try {
            meta = ((id (*)(id, SEL))objc_msgSend)(vm, metaSel);
        } @catch (__unused id e) {
        }
    }

    return mgServerIdFromMetadata(meta);
}

static BOOL mgCellIsPreserved(id cell) {
    NSString *sid = mgCellServerId(cell);
    return sid.length && [mgGetPreservedIds() containsObject:sid];
}

static BOOL mgCellSenderIsCurrentUser(id cell) {
    NSString *sid = mgCellServerId(cell);
    if (!sid.length)
        return NO;
    NSNumber *sentByOwner = mgSentByOwnerMap()[sid];
    if ([sentByOwner isKindOfClass:NSNumber.class])
        return sentByOwner.boolValue;
    NSString *senderPk = mgSenderMap()[sid];
    NSString *currentPk = mgCurrentUserPk();
    return senderPk.length && currentPk.length && [senderPk isEqualToString:currentPk];
}

static UIView *mgAccessoryWrapper(UIView *view) {
    UIView *cur = view;

    while (cur && cur.superview) {
        CGSize s = cur.frame.size;
        if (s.width >= 32.0 && s.width <= 64.0 && fabs(s.width - s.height) < 6.0)
            return cur;
        cur = cur.superview;
    }

    return view;
}

static void mgSetTrailingAccessoriesHidden(id cell, BOOL hidden) {
    NSArray *views = mgIvarAny(cell, @[ @"_tappableAccessoryViews", @"tappableAccessoryViews" ]);
    if (![views isKindOfClass:NSArray.class])
        return;

    for (UIView *v in views) {
        if (![v isKindOfClass:UIView.class])
            continue;
        UIView *wrap = mgAccessoryWrapper(v);
        wrap.hidden = hidden;
        if (wrap != v)
            v.hidden = hidden;
    }
}

static CGRect mgMessageContentRectInHost(id cell, UIView *content, UIView *host) {
    if (!content || !host)
        return CGRectZero;
    CGRect rect = [host convertRect:content.bounds fromView:content];
    if (CGRectGetWidth(rect) > 1.0 && CGRectGetHeight(rect) > 1.0)
        return rect;

    CGSize size = CGSizeZero;
    if ([cell respondsToSelector:@selector(messageContentSize)]) {
        @try {
            size = ((CGSize (*)(id, SEL))objc_msgSend)(cell, @selector(messageContentSize));
        } @catch (__unused id e) {
        }
    }
    if (size.width <= 1.0 || size.height <= 1.0)
        return rect;

    CGFloat xOffset = mgDoubleIvarAny(cell, @[ @"_messageBubbleXOffset", @"messageBubbleXOffset" ], 0.0);

    CGRect hostBounds = host.bounds;
    CGFloat x = xOffset;
    if (x <= 0.0 || x > CGRectGetWidth(hostBounds))
        x = CGRectGetMinX(rect);
    CGFloat y = CGRectGetMidY(rect) - (size.height / 2.0);
    if (!isfinite(y) || y < 0.0 || y > CGRectGetHeight(hostBounds))
        y = CGRectGetMidY(hostBounds) - (size.height / 2.0);
    return CGRectMake(x, y, size.width, size.height);
}

static void mgPositionIndicatorBadge(UIView *badge, id cell, UIView *content, UIView *host, BOOL sentByCurrentUser) {
    if (!badge || !content || !host)
        return;
    CGRect contentRect = mgMessageContentRectInHost(cell, content, host);
    CGFloat frameSize = 44.0;
    CGFloat x = sentByCurrentUser ? CGRectGetMinX(contentRect) - frameSize : CGRectGetMaxX(contentRect);
    CGFloat y = CGRectGetMidY(contentRect) - (frameSize / 2.0);

    if (!isfinite(x) || !isfinite(y)) {
        badge.hidden = YES;
        return;
    }

    badge.hidden = NO;
    badge.frame = CGRectMake(x, y, frameSize, frameSize);
}

static void mgUpdateCellIndicator(id cell) {
    if (![cell isKindOfClass:UIView.class])
        return;

    UIView *view = (UIView *)cell;
    UIView *old = objc_getAssociatedObject(cell, &kMGPreservedIndicatorBadgeKey) ?: [view viewWithTag:MG_PRESERVED_TAG];

    if (!mgIndicatorEnabled()) {
        if (old)
            [old removeFromSuperview];
        objc_setAssociatedObject(cell, &kMGPreservedIndicatorBadgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        mgSetTrailingAccessoriesHidden(cell, NO);
        return;
    }

    BOOL preserved = mgCellIsPreserved(cell);

    if (!preserved) {
        if (old)
            [old removeFromSuperview];
        objc_setAssociatedObject(cell, &kMGPreservedIndicatorBadgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        mgSetTrailingAccessoriesHidden(cell, NO);
        return;
    }

    mgSetTrailingAccessoriesHidden(cell, YES);
    BOOL sentByCurrentUser = mgCellSenderIsCurrentUser(cell);
    NSNumber *oldDirection = old ? objc_getAssociatedObject(old, &kMGPreservedIndicatorOwnMessageKey) : nil;
    NSString *oldStyle = old ? objc_getAssociatedObject(old, &kMGPreservedIndicatorStyleKey) : nil;
    UIView *content = mgIvarAny(cell, @[ @"_messageContentContainerView",
                                          @"$__lazy_storage_$_messageContentContainerView" ])
                          ?: view;
    UIView *host = nil;
    if ([cell isKindOfClass:UICollectionViewCell.class])
        host = ((UICollectionViewCell *)cell).contentView;
    if (!host)
        host = view;

    if (old && [oldDirection isKindOfClass:NSNumber.class] && oldDirection.boolValue == sentByCurrentUser && [oldStyle isEqualToString:@"undo_filled_secondary_circle_44"] && old.superview == host) {
        mgPositionIndicatorBadge(old, cell, content, host, sentByCurrentUser);
        objc_setAssociatedObject(cell, &kMGPreservedIndicatorBadgeKey, old, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (old)
        [old removeFromSuperview];

    UIView *badge = UIView.new;
    badge.tag = MG_PRESERVED_TAG;
    badge.backgroundColor = UIColor.clearColor;
    badge.accessibilityLabel = MGL(@"A11Y_BADGE_UNSENT");
    badge.userInteractionEnabled = NO;
    objc_setAssociatedObject(badge, &kMGPreservedIndicatorOwnMessageKey, @(sentByCurrentUser), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(badge, &kMGPreservedIndicatorStyleKey, @"undo_filled_secondary_circle_44", OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIView *background = UIView.new;
    background.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    background.layer.cornerRadius = 16.0;
    background.layer.masksToBounds = YES;
    background.translatesAutoresizingMaskIntoConstraints = NO;
    [badge addSubview:background];

    UIImageView *icon = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"undo_filled"
                                                                                   pointSize:16.0
                                                                               renderingMode:UIImageRenderingModeAlwaysTemplate]];
    icon.tintColor = [MGUtils MGColor_InstagramPrimaryText];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [background addSubview:icon];

    [host addSubview:badge];
    mgPositionIndicatorBadge(badge, cell, content, host, sentByCurrentUser);

    [NSLayoutConstraint activateConstraints:@[
        [background.centerXAnchor constraintEqualToAnchor:badge.centerXAnchor],
        [background.centerYAnchor constraintEqualToAnchor:badge.centerYAnchor],
        [background.widthAnchor constraintEqualToConstant:32.0],
        [background.heightAnchor constraintEqualToConstant:32.0],
        [icon.centerXAnchor constraintEqualToAnchor:background.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:background.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:16.0],
        [icon.heightAnchor constraintEqualToConstant:16.0],
    ]];

    objc_setAssociatedObject(cell, &kMGPreservedIndicatorBadgeKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void (*orig_configureCell)(id, SEL, id, id, id);
static void new_configureCell(id self, SEL _cmd, id vm, id ringSpec, id config) {
    orig_configureCell(self, _cmd, vm, ringSpec, config);

    if (!mgIndicatorEnabled())
        return;

    NSString *sid = mgCellServerId(self);
    if (sid.length) {
        id meta = nil;
        SEL metaSel = NSSelectorFromString(@"messageMetadata");

        if ([vm respondsToSelector:metaSel]) {
            @try {
                meta = ((id (*)(id, SEL))objc_msgSend)(vm, metaSel);
            } @catch (__unused id e) {
            }
        }

        NSString *pk = mgStringValue(mgIvar(meta, "_senderPk"));
        if (pk.length) {
            mgTrackSenderPk(sid, pk);
            NSString *currentPk = mgCurrentUserPk();
            if (currentPk.length)
                mgTrackSentByOwner(sid, [pk isEqualToString:currentPk]);
        }
    }

    mgUpdateCellIndicator(self);
}

static void (*orig_cellLayoutSubviews)(id, SEL);
static void new_cellLayoutSubviews(id self, SEL _cmd) {
    orig_cellLayoutSubviews(self, _cmd);

    // Hot path: only cells that actually carry an indicator badge need work here,
    // and that work is a pure reposition. Add/remove decisions stay in
    // configureCell / mgRefreshVisibleCellIndicators. The common cell exits with
    // a single associated-object read — no pref read, no subtree search, no
    // metadata lookup.
    UIView *badge = objc_getAssociatedObject(self, &kMGPreservedIndicatorBadgeKey);
    UIView *host = badge.superview;
    if (!badge || !host)
        return;
    if (!mgIndicatorEnabled())
        return;

    BOOL sentByCurrentUser = [objc_getAssociatedObject(badge, &kMGPreservedIndicatorOwnMessageKey) boolValue];
    UIView *content = mgIvarAny(self, @[ @"_messageContentContainerView",
                                          @"$__lazy_storage_$_messageContentContainerView" ])
                          ?: (UIView *)self;
    mgPositionIndicatorBadge(badge, self, content, host, sentByCurrentUser);
}

static void (*orig_addAccessory)(id, SEL, id);
static void new_addAccessory(id self, SEL _cmd, id view) {
    orig_addAccessory(self, _cmd, view);

    if (!mgIndicatorEnabled() || !mgCellIsPreserved(self) || ![view isKindOfClass:UIView.class])
        return;

    UIView *wrap = mgAccessoryWrapper(view);
    wrap.hidden = YES;
    if (wrap != view)
        ((UIView *)view).hidden = YES;
}

static id (*orig_actionLogInit)(id, SEL, id, id, id, id, id, BOOL, BOOL, id);
static id new_actionLogInit(id self, SEL _cmd, id message, id title, id attrs, id parts, id type, BOOL collapsible, BOOL hidden, id genAI) {
    id result = orig_actionLogInit(self, _cmd, message, title, attrs, parts, type, collapsible, hidden, genAI);

    @try {
        SEL sel = @selector(messageId);
        if ([result respondsToSelector:sel]) {
            NSString *sid = mgStringValue(((id (*)(id, SEL))objc_msgSend)(result, sel));
            if (sid.length)
                mgTrackContentClass(sid, @"IGDirectThreadActionLog");
        }
    } @catch (__unused id e) {
    }

    return result;
}

static BOOL mgHook(Class cls, SEL sel, IMP imp, IMP *orig) {
    if (!cls || !class_getInstanceMethod(cls, sel))
        return NO;
    MSHookMessageEx(cls, sel, imp, orig);
    return YES;
}

%ctor {
    Class cacheCls = NSClassFromString(@"IGDirectCacheUpdatesApplicator");
    if (!mgHook(cacheCls, NSSelectorFromString(@"_applyThreadUpdates:completion:userAccess:"), (IMP)new_applyUpdatesUserAccess, (IMP *)&orig_applyUpdatesUserAccess) && !mgHook(cacheCls, NSSelectorFromString(@"_applyThreadUpdates:completion:"), (IMP)new_applyUpdatesCompletion, (IMP *)&orig_applyUpdatesCompletion)) {
        mgHook(cacheCls, NSSelectorFromString(@"_applyThreadUpdates:"), (IMP)new_applyUpdatesOnly, (IMP *)&orig_applyUpdatesOnly);
    }

    Class removeCls = NSClassFromString(@"IGDirectMessageOutgoingUpdateRemoveMessagesMutationProcessor");
    mgHook(removeCls, NSSelectorFromString(@"executeWithResultHandler:accessoryPackage:"), (IMP)new_removeMutationExecute, (IMP *)&orig_removeMutationExecute);

    Class cellCls = mgDirectMessageCellClass();
    // IG 448 renamed the trailing launcherSet: argument to mobileConfig: with the same shape.
    if (!mgHook(cellCls, NSSelectorFromString(@"configureWithViewModel:ringViewSpecFactory:mobileConfig:"), (IMP)new_configureCell, (IMP *)&orig_configureCell)) {
        mgHook(cellCls, NSSelectorFromString(@"configureWithViewModel:ringViewSpecFactory:launcherSet:"), (IMP)new_configureCell, (IMP *)&orig_configureCell);
    }
    mgHook(cellCls, @selector(layoutSubviews), (IMP)new_cellLayoutSubviews, (IMP *)&orig_cellLayoutSubviews);
    mgHook(cellCls, NSSelectorFromString(@"_addTappableAccessoryView:"), (IMP)new_addAccessory, (IMP *)&orig_addAccessory);

    Class actionLogCls = NSClassFromString(@"IGDirectThreadActionLog");
    mgHook(actionLogCls, NSSelectorFromString(@"initWithMessage:title:textAttributes:textParts:actionLogType:collapsible:hidden:genAIMetadata:"), (IMP)new_actionLogInit, (IMP *)&orig_actionLogInit);

    if (!mgIndicatorEnabled()) {
        mgPreservedByPk = NSMutableDictionary.dictionary;
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MG_PRESERVED_IDS_KEY];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:MG_PRESERVED_LEGACY_KEY];
    }
}

void MGInstallKeepDeletedMessagesHooksIfEnabled(void) {
    // Hooks are installed from %ctor so logging can observe inserts even when
    // keep-deleted itself is disabled.
}
