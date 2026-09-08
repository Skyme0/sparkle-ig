#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

id MGObjectForSelector(id target, NSString *selectorName);
id MGKVCObject(id target, NSString *key);
NSArray *MGArrayFromCollection(id collection);
NSURL *MGURLFromValue(id value);
NSString *MGStringFromValue(id value);
NSString *MGClassName(id object);

NSString *MGUsernameFromMediaObject(id media);
NSString *MGCaptionFromMediaObject(id media);
NSString *MGSessionUsernameFromController(UIViewController *controller);

/// Stable sender identifier carried by Direct message envelopes. Visual-message
/// payloads frequently omit a username, so privacy gates should prefer this when
/// one is available and fall back to thread context when it is not.
NSString *MGDirectSenderPKFromMessage(id message);

id MGDirectCurrentMessageFromController(UIViewController *controller);
id MGDirectResolvedMediaFromController(UIViewController *controller);
NSInteger MGDirectCurrentIndexFromController(UIViewController *controller);
NSString *MGDirectUsernameFromController(UIViewController *controller);

#ifdef __cplusplus
}
#endif
