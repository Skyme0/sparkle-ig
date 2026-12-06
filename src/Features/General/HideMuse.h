#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Whether this Instagram build has the share sheet Muse destination (not 410).
BOOL MGHideMuseShareSheetIsAvailable(void);

/// Whether this Instagram build has the profile navigation bar Muse button (not 410).
BOOL MGHideMuseProfileButtonIsAvailable(void);

void MGInstallHideMuseHooksIfNeeded(void);

#ifdef __cplusplus
}
#endif
