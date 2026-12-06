#import <Foundation/Foundation.h>

#import "MGNotificationPillView.h"

NS_ASSUME_NONNULL_BEGIN

// A rolling on-device log of every notification MartyGram raises, including ones
// whose group is set to Haptic Only or Off, so an activity alert or an unsent
// message that flashed by (or was silenced) can be read later.

FOUNDATION_EXPORT NSString *const kMGNotificationHistoryEnabledKey;
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryDidChangeNotification;

// Entry keys.
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryIdentifierKey; // NSString
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryTitleKey;      // NSString
FOUNDATION_EXPORT NSString *const kMGNotificationHistorySubtitleKey;   // NSString, may be empty
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryIconKey;       // NSString, may be empty
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryToneKey;       // NSNumber (MGNotificationTone)
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryDateKey;       // NSNumber, seconds since 1970
FOUNDATION_EXPORT NSString *const kMGNotificationHistoryAccountKey;    // NSString, may be empty

FOUNDATION_EXPORT const NSUInteger kMGNotificationHistoryLimit;

#ifdef __cplusplus
extern "C" {
#endif

void MGNotificationHistoryRecord(NSString *_Nullable identifier,
                                 NSString *_Nullable title,
                                 NSString *_Nullable subtitle,
                                 NSString *_Nullable iconResource,
                                 MGNotificationTone tone);

// Newest first. Scoped to the active account when Per-Account Settings is on.
NSArray<NSDictionary *> *MGNotificationHistoryEntries(void);

// Clears what MGNotificationHistoryEntries() returns (the active account's entries
// when Per-Account Settings is on, otherwise everything).
void MGNotificationHistoryClear(void);

// Pure helpers, exposed for the viewer.
NSDictionary *_Nullable MGNotificationHistoryMakeEntry(NSString *_Nullable identifier,
                                                       NSString *_Nullable title,
                                                       NSString *_Nullable subtitle,
                                                       NSString *_Nullable iconResource,
                                                       MGNotificationTone tone,
                                                       NSDate *date,
                                                       NSString *_Nullable accountPK);
NSArray<NSDictionary *> *MGNotificationHistoryAppending(NSArray<NSDictionary *> *entries,
                                                        NSDictionary *entry,
                                                        NSUInteger limit);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
