#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#import <substrate.h>

#import "../../Shared/Messages/MGDirectLocalSeen.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Shared/i18n/MGStrings.h"
#import "../../Utils.h"
#import "DirectSeenReceiptGuard.h"

// Manually Mark Seen keeps read receipts back where the chat decides to mark
// itself seen. If Instagram gains another path to that decision, a receipt would
// go out while MartyGram still shows the chat as not seen by the sender, and with
// Keep Seen Locally the chat already looks read, so nothing would give it away.
//
// Every read receipt leaves through IGDirectOutgoingUpdateService as an update
// action whose mark-seen field is set, both for one message and for a batch.
// This guard sits there: a receipt for a chat that manual seen covers is dropped
// unless MartyGram opened a window for it just before (the eye button and the
// Mark Seen On options do). A dropped receipt is logged with its caller and
// shown once, so a broken first lock is visible straight away.

static const NSTimeInterval kMGSeenReceiptGuardAllowDuration = 2.0;
static const NSTimeInterval kMGSeenReceiptGuardNotifyInterval = 60.0;
static NSString *const kMGSeenReceiptGuardAnyThread = @"*";

static os_unfair_lock MGSeenReceiptGuardLock = OS_UNFAIR_LOCK_INIT;
static CFAbsoluteTime MGSeenReceiptGuardAllowedUntil = 0;
static NSString *MGSeenReceiptGuardAllowedThreadId = nil;
static NSMutableDictionary<NSString *, NSNumber *> *MGSeenReceiptGuardLastNotified = nil;

// The window covers every chat: the receipt's chat id is read off Instagram's
// thread key, and a mismatch with the chat MartyGram resolved must never block the
// eye button. A mismatch is only logged.
void MGDirectSeenReceiptGuardAllow(NSString *threadId) {
    os_unfair_lock_lock(&MGSeenReceiptGuardLock);
    MGSeenReceiptGuardAllowedUntil = CFAbsoluteTimeGetCurrent() + kMGSeenReceiptGuardAllowDuration;
    MGSeenReceiptGuardAllowedThreadId = [threadId copy];
    os_unfair_lock_unlock(&MGSeenReceiptGuardLock);
}

static BOOL MGSeenReceiptGuardIsAllowed(NSString *threadId) {
    os_unfair_lock_lock(&MGSeenReceiptGuardLock);
    BOOL allowed = MGSeenReceiptGuardAllowedUntil > CFAbsoluteTimeGetCurrent();
    NSString *expected = MGSeenReceiptGuardAllowedThreadId;
    os_unfair_lock_unlock(&MGSeenReceiptGuardLock);
    if (allowed && expected.length > 0 && threadId.length > 0 && ![expected isEqualToString:threadId])
        MGLog(@"Messages", @"[MartyGram SeenGuard] Allowed receipt for another chat expected=%@ thread=%@", expected, threadId);
    return allowed;
}

// The update action's mark-seen field: set for a read receipt, nil for reactions,
// unsends and the other message updates that share this path.
static BOOL MGSeenReceiptGuardIsReceipt(id update) {
    return [MGUtils getIvarForObj:update name:"_markSeen_type"] != nil;
}

// IGDirectThreadKey → IGDirectDjangoThreadIdentifier → server thread id.
static NSString *MGSeenReceiptGuardThreadId(id threadKey) {
    id identifier = [MGUtils getIvarForObj:threadKey name:"_djangoThread_identifier"];
    id threadId = [MGUtils getIvarForObj:identifier name:"_serverThread_threadId"];
    if ([threadId isKindOfClass:NSString.class] && [threadId length] > 0)
        return threadId;
    SEL selector = NSSelectorFromString(@"threadId");
    if ([threadKey respondsToSelector:selector]) {
        threadId = ((id (*)(id, SEL))objc_msgSend)(threadKey, selector);
        if ([threadId isKindOfClass:NSString.class] && [threadId length] > 0)
            return threadId;
    }
    return nil;
}

// YES when the receipt must not leave.
static BOOL MGSeenReceiptGuardShouldBlock(id update, id threadKey, NSString *path) {
    if (!MGSeenReceiptGuardIsReceipt(update))
        return NO;
    NSString *threadId = MGSeenReceiptGuardThreadId(threadKey);
    // Without a chat id the global setting decides, as for any chat not listed.
    if (!MGDirectLocalSeenAppliesToThreadId(threadId)) {
        MGLog(@"Messages", @"[MartyGram SeenGuard] Receipt passed, manual seen off for chat path=%@ thread=%@ account=%@ manualSeen=%d", path,
               threadId ?: @"(unknown)", [MGUtils currentUserPK] ?: @"(none)", [MGUtils getBoolPref:@"msgs_manual_seen"]);
        return NO;
    }
    if (MGSeenReceiptGuardIsAllowed(threadId)) {
        MGLog(@"Messages", @"[MartyGram SeenGuard] Receipt sent by MartyGram path=%@ thread=%@", path, threadId ?: @"(unknown)");
        return NO;
    }

    NSArray<NSString *> *stack = [NSThread callStackSymbols];
    MGLog(@"Messages", @"[MartyGram SeenGuard] BLOCKED receipt path=%@ thread=%@ key=%@ caller=%@", path, threadId ?: @"(unknown)",
           NSStringFromClass([threadKey class]), [[stack subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)12, stack.count))] componentsJoinedByString:@" | "]);

    NSString *notifyKey = threadId ?: kMGSeenReceiptGuardAnyThread;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    os_unfair_lock_lock(&MGSeenReceiptGuardLock);
    if (!MGSeenReceiptGuardLastNotified)
        MGSeenReceiptGuardLastNotified = [NSMutableDictionary dictionary];
    BOOL notify = now - [MGSeenReceiptGuardLastNotified[notifyKey] doubleValue] > kMGSeenReceiptGuardNotifyInterval;
    if (notify)
        MGSeenReceiptGuardLastNotified[notifyKey] = @(now);
    os_unfair_lock_unlock(&MGSeenReceiptGuardLock);
    if (notify) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MGNotify(kMGNotificationDirectSeenReceiptBlocked, MGL(@"MESSAGES_SEEN_GUARD_BLOCKED_TITLE"), MGL(@"MESSAGES_SEEN_GUARD_BLOCKED_SUBTITLE"),
                      @"eye_off", MGNotificationToneError);
        });
    }
    return YES;
}

static id (*MGSeenReceiptGuardOrigSendUpdate)(id, SEL, id, id, id, id, id, long long, id, id, BOOL, BOOL, BOOL) = NULL;

static id MGSeenReceiptGuardSendUpdate(id self, SEL _cmd, id update, id messageId, id threadKey, id clientContext, id sentDate, long long productType,
                                        id foaLogger, id igdLogger, BOOL isTAMMessage, BOOL isInstamadillo, BOOL isInstamadilloTTLC) {
    if (MGSeenReceiptGuardShouldBlock(update, threadKey, @"single"))
        return nil;
    return MGSeenReceiptGuardOrigSendUpdate(self, _cmd, update, messageId, threadKey, clientContext, sentDate, productType, foaLogger, igdLogger, isTAMMessage,
                                             isInstamadillo, isInstamadilloTTLC);
}

static id (*MGSeenReceiptGuardOrigSendBatch)(id, SEL, id, id, id, id) = NULL;

static id MGSeenReceiptGuardSendBatch(id self, SEL _cmd, id update, id messageIds, id threadKey, id clientContexts) {
    if (MGSeenReceiptGuardShouldBlock(update, threadKey, @"batch"))
        return nil;
    return MGSeenReceiptGuardOrigSendBatch(self, _cmd, update, messageIds, threadKey, clientContexts);
}

void MGInstallDirectSeenReceiptGuardIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class service = NSClassFromString(@"IGDirectOutgoingUpdateService");
        // One literal per selector so the version diff can match it.
        SEL single = NSSelectorFromString(@"sendMessageUpdate:messageId:threadKey:originalMessageClientContext:sentDate:productType:foaS2SLogger:igdS2SLogger:isTAMMessage:isInstamadillo:isInstamadilloTTLC:");
        SEL batch = NSSelectorFromString(@"sendBatchMessageUpdate:messageIds:threadKey:messageClientContexts:");
        BOOL singleHooked = service && class_getInstanceMethod(service, single);
        BOOL batchHooked = service && class_getInstanceMethod(service, batch);
        if (singleHooked)
            MSHookMessageEx(service, single, (IMP)MGSeenReceiptGuardSendUpdate, (IMP *)&MGSeenReceiptGuardOrigSendUpdate);
        if (batchHooked)
            MSHookMessageEx(service, batch, (IMP)MGSeenReceiptGuardSendBatch, (IMP *)&MGSeenReceiptGuardOrigSendBatch);

        // What the guard reads off each send, so an Instagram update that moves it
        // shows up here instead of letting receipts through unnoticed.
        Class action = NSClassFromString(@"IGDirectMessageOutgoingUpdateAction");
        Class threadKey = NSClassFromString(@"IGDirectThreadKey");
        Class identifier = NSClassFromString(@"IGDirectDjangoThreadIdentifier");
        BOOL markSeenField = action && class_getInstanceVariable(action, "_markSeen_type");
        BOOL threadKeyField = threadKey && class_getInstanceVariable(threadKey, "_djangoThread_identifier");
        BOOL threadIdField = identifier && class_getInstanceVariable(identifier, "_serverThread_threadId");
        MGLog(@"Messages", @"[MartyGram SeenGuard] Installed single=%d batch=%d markSeen=%d threadKey=%d threadId=%d", singleHooked, batchHooked, markSeenField,
               threadKeyField, threadIdField);
    });
}
