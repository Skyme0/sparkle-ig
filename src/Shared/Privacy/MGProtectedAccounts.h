#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A small, hardcoded allowlist of accounts MartyGram refuses to expose to its
/// own surveillance-style features (fake read receipts, active-status/typing
/// spoofing, story/DM auto-save, deleted-message logging, profile-visit
/// tracking, screenshot-notification bypass) no matter which installer is
/// running the tweak or what they've configured. Not user-configurable by
/// design — this protects the listed accounts FROM MartyGram users, not the
/// other way around.
FOUNDATION_EXPORT BOOL MGIsProtectedUsername(NSString *_Nullable username);

/// YES when free text (a notification title, a log line) names a protected
/// account, matched case-insensitively on the username.
FOUNDATION_EXPORT BOOL MGTextMentionsProtectedAccount(NSString *_Nullable text);

/// Convenience for the common {"pk", "username", "fullName"} user-dictionary
/// shape shared by Direct thread rosters and story contexts. As a side effect,
/// remembers the pk<->protected-username mapping (see below) for call sites
/// that only ever see a bare pk.
FOUNDATION_EXPORT BOOL MGUsersIncludeProtectedAccount(NSArray<NSDictionary *> *_Nullable users);

/// Some hooks (presence updates, story-seen streams) only ever see a bare pk,
/// never a username. There's no way to hardcode a pk for an account we only
/// know by handle, so instead we learn it: any code path that resolves a full
/// {pk, username} pair for the protected account calls this once, and pk-only
/// checks consult the cache afterwards. Until the first such sighting this
/// session (e.g. opening a DM thread with the account), pk-only checks miss.
FOUNDATION_EXPORT void MGRegisterProtectedAccountIdentity(NSString *_Nullable pk, NSString *_Nullable username);
FOUNDATION_EXPORT BOOL MGIsProtectedPK(NSString *_Nullable pk);

/// Same idea, keyed by an arbitrary scope id (a DM thread id, a story media id,
/// ...) instead of a pk: hooks that only see the scope id later, not the
/// roster, can still be gated once some other hook has seen this scope's
/// full user list at least once this session.
FOUNDATION_EXPORT void MGRegisterProtectedScope(NSString *_Nullable scopeId, NSArray<NSDictionary *> *_Nullable users);
FOUNDATION_EXPORT BOOL MGIsProtectedScope(NSString *_Nullable scopeId);

/// Returns YES when a Direct-media payload or its viewer/thread belongs to a
/// protected account. This deliberately combines username, sender-pk, roster,
/// and remembered-thread checks because current Instagram visual-message
/// payloads do not consistently expose all four identifiers.
FOUNDATION_EXPORT BOOL MGProtectedAccountAppliesToDirectSource(id _Nullable media,
                                                               id _Nullable contextSource);

NS_ASSUME_NONNULL_END
