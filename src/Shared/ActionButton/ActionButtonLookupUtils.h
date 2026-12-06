#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

id MGObjectForSelector(id target, NSString *selectorName);
id MGKVCObject(id target, NSString *key);
/// YES when `-valueForKey:` on `target` would find something for `key` rather than fall
/// through to `-valueForUndefinedKey:` and throw. Mirrors Foundation's documented accessor
/// search, so guarding a KVC read with it changes no result, only skips the thrown and
/// caught NSUnknownKeyException that a miss otherwise costs. Speculative key probing over
/// Instagram's models misses far more often than it hits, so those throws added up to
/// hundreds per viewer session.
BOOL MGKVCKeyIsResolvable(id target, NSString *key);
NSArray *MGArrayFromCollection(id collection);
NSURL *MGURLFromValue(id value);
NSString *MGStringFromValue(id value);
NSString *MGClassName(id object);
/// The IGMedia a reels viewer cell (video or carousel) is showing, or nil.
id MGSundialCellMedia(id cell);

NSString *MGUsernameFromMediaObject(id media);
NSString *MGCaptionFromMediaObject(id media);
NSString *MGSessionUsernameFromController(UIViewController *controller);

id MGDirectCurrentMessageFromController(UIViewController *controller);
id MGDirectResolvedMediaFromController(UIViewController *controller);
NSInteger MGDirectCurrentIndexFromController(UIViewController *controller);
NSString *MGDirectUsernameFromController(UIViewController *controller);

#ifdef __cplusplus
}
#endif
