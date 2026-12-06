#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

FOUNDATION_EXPORT BOOL MGFlexIsBundled(void);
FOUNDATION_EXPORT BOOL MGFlexIsLoaded(void);
FOUNDATION_EXPORT BOOL MGFlexLoadIfNeeded(void);
FOUNDATION_EXPORT void MGFlexShowExplorer(NSString *trigger);
FOUNDATION_EXPORT Class _Nullable MGFlexWindowClass(void);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
