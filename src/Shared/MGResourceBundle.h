#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// MartyGram's resource bundle in rootless, rootful, sideloaded, and development
/// layouts. The result is cached after the first successful lookup.
FOUNDATION_EXPORT NSBundle *_Nullable MGResourceBundle(void);
FOUNDATION_EXPORT NSString *_Nullable MGResourceBundlePath(void);
FOUNDATION_EXPORT NSString *_Nullable MGResourcePath(NSString *relativePath);

NS_ASSUME_NONNULL_END
