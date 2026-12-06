#import "MGProtectedAccounts.h"

#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../Messages/MGDirectSeenContext.h"
#import "../../Utils.h"

static NSSet<NSString *> *MGProtectedUsernameSet(void) {
    static NSSet<NSString *> *set;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSSet setWithObjects:@"_martil._", @"martilleft", nil];
    });
    return set;
}

BOOL MGIsProtectedUsername(NSString *username) {
    if (username.length == 0)
        return NO;
    return [MGProtectedUsernameSet() containsObject:username.lowercaseString];
}

BOOL MGTextMentionsProtectedAccount(NSString *text) {
    if (text.length == 0)
        return NO;
    NSString *lowered = text.lowercaseString;
    for (NSString *username in MGProtectedUsernameSet()) {
        if ([lowered containsString:username])
            return YES;
    }
    return NO;
}

static NSMutableSet<NSString *> *MGProtectedPKCache(void) {
    static NSMutableSet<NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableSet set];
    });
    return cache;
}

void MGRegisterProtectedAccountIdentity(NSString *pk, NSString *username) {
    if (pk.length == 0 || !MGIsProtectedUsername(username))
        return;
    @synchronized(MGProtectedPKCache()) {
        [MGProtectedPKCache() addObject:pk];
    }
}

BOOL MGIsProtectedPK(NSString *pk) {
    if (pk.length == 0)
        return NO;
    @synchronized(MGProtectedPKCache()) {
        return [MGProtectedPKCache() containsObject:pk];
    }
}

static NSMutableSet<NSString *> *MGProtectedScopeCache(void) {
    static NSMutableSet<NSString *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableSet set];
    });
    return cache;
}

void MGRegisterProtectedScope(NSString *scopeId, NSArray<NSDictionary *> *users) {
    if (scopeId.length == 0 || !MGUsersIncludeProtectedAccount(users))
        return;
    @synchronized(MGProtectedScopeCache()) {
        [MGProtectedScopeCache() addObject:scopeId];
    }
}

BOOL MGIsProtectedScope(NSString *scopeId) {
    if (scopeId.length == 0)
        return NO;
    @synchronized(MGProtectedScopeCache()) {
        return [MGProtectedScopeCache() containsObject:scopeId];
    }
}

BOOL MGUsersIncludeProtectedAccount(NSArray<NSDictionary *> *users) {
    if (![users isKindOfClass:NSArray.class])
        return NO;
    BOOL found = NO;
    for (NSDictionary *user in users) {
        if (![user isKindOfClass:NSDictionary.class])
            continue;
        NSString *username = [user[@"username"] isKindOfClass:NSString.class] ? user[@"username"] : nil;
        if (!MGIsProtectedUsername(username))
            continue;
        NSString *pk = [user[@"pk"] isKindOfClass:NSString.class] ? user[@"pk"] : nil;
        MGRegisterProtectedAccountIdentity(pk, username);
        found = YES;
    }
    return found;
}

BOOL MGProtectedAccountAppliesToDirectSource(id media, id contextSource) {
    NSString *username = MGUsernameFromMediaObject(media);
    NSString *senderPK = MGDirectSenderPKFromMessage(media);
    if (MGIsProtectedUsername(username)) {
        MGRegisterProtectedAccountIdentity(senderPK, username);
        return YES;
    }
    if (MGIsProtectedPK(senderPK))
        return YES;

    MGDirectThreadContext *context = MGDirectThreadContextFromSource(contextSource ?: media);
    BOOL rosterIncludesProtectedAccount = MGUsersIncludeProtectedAccount(context.users);

    // Reading the roster above also learns the protected account's PK. In a
    // group, use that identity only when it matches this message's sender;
    // membership by itself must not turn protection on for every participant.
    if (MGIsProtectedPK(senderPK))
        return YES;

    // The viewer's sender resolver can recover a username through Instagram's
    // Direct cache even when neither the visual message nor the thread roster
    // exposes it directly.
    UIViewController *controller = nil;
    if ([contextSource isKindOfClass:UIViewController.class])
        controller = (UIViewController *)contextSource;
    else if ([contextSource isKindOfClass:UIView.class])
        controller = [MGUtils nearestViewControllerForView:(UIView *)contextSource];
    if (controller) {
        NSString *resolvedUsername = MGDirectUsernameFromController(controller);
        if (MGIsProtectedUsername(resolvedUsername)) {
            MGRegisterProtectedAccountIdentity(senderPK, resolvedUsername);
            return YES;
        }
    }

    // A one-to-one thread has exactly one remote identity, so its roster/scope
    // is a safe fallback when a visual-message payload omits sender fields. A
    // group must stay sender-specific and never enter the thread-wide cache.
    if (!context.isGroup) {
        MGRegisterProtectedScope(context.threadId, context.users);
        if (rosterIncludesProtectedAccount || MGIsProtectedScope(context.threadId))
            return YES;
    }

    return NO;
}
