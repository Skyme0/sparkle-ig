#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

void MGInstallDirectLocalSeenHooksIfNeeded(void);

/// Instagram wanted to mark the open chat seen and manual seen held it back.
void MGDirectLocalSeenNoteThreadViewed(NSString *_Nullable threadId);

/// Bracket the eye button's mark: Instagram's own read state is shown while it
/// decides what to send, then the chat is recorded as sent.
void MGDirectLocalSeenWillSendReceipt(NSString *_Nullable threadId);
void MGDirectLocalSeenDidSendReceipt(NSString *_Nullable threadId);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
