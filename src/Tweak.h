#import <Foundation/Foundation.h>

// * Tweak version *
extern NSString *MGVersionString;

// Variables that work across features
extern __weak id MGPendingDirectVisualMessageToMarkSeen;
extern NSString *MGForcedStorySeenMediaPK;
extern BOOL MGForceMarkStoryAsSeen;
extern BOOL MGForceStoryAutoAdvance;

NSString *MGStoryMediaIdentifier(id media);
