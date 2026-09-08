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

id MGDirectCurrentMessageFromController(UIViewController *controller);
id MGDirectResolvedMediaFromController(UIViewController *controller);
NSInteger MGDirectCurrentIndexFromController(UIViewController *controller);
NSString *MGDirectUsernameFromController(UIViewController *controller);

#ifdef __cplusplus
}
#endif
