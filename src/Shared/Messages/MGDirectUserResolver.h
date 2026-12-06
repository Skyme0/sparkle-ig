// Shared PK → IGUser resolver. The active IGDirectCacheUpdatesApplicator is
// captured by KeepDeletedMessages's `_applyThreadUpdates:` hook (always
// installed regardless of the keep-deleted pref), so lookups work for any
// feature that lands a senderId.

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

void mgDirectUserResolverSetActiveApplicator(id applicator);

id _Nullable mgDirectUserResolverUserForPK(NSString *_Nullable pk);
NSString *_Nullable mgDirectUserResolverUsernameForPK(NSString *_Nullable pk);
NSString *_Nullable mgDirectUserResolverProfilePicURLStringForPK(NSString *_Nullable pk);

// IGUser field extraction — KVC-based, exception-safe.
NSString *_Nullable mgDirectUserResolverPKFromUser(id _Nullable user);
NSString *_Nullable mgDirectUserResolverUsernameFromUser(id _Nullable user);
NSString *_Nullable mgDirectUserResolverProfilePicURLStringFromUser(id _Nullable user);

#ifdef __cplusplus
}
#endif
