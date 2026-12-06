#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, MGImageFormat) {
    MGImageFormatUnknown = 0,
    MGImageFormatJPEG,
    MGImageFormatPNG,
    MGImageFormatGIF,
    MGImageFormatWebP,
    MGImageFormatMP4,
};

FOUNDATION_EXPORT MGImageFormat MGImageFormatForData(NSData *_Nullable data);
FOUNDATION_EXPORT MGImageFormat MGImageFormatForFileURL(NSURL *_Nullable fileURL);
FOUNDATION_EXPORT NSString *_Nullable MGFileExtensionForImageFormat(MGImageFormat format);
FOUNDATION_EXPORT NSString *_Nullable MGMIMETypeForImageFormat(MGImageFormat format);
FOUNDATION_EXPORT NSString *_Nullable MGFileExtensionForMediaResponse(NSData *_Nullable data,
                                                                       NSURLResponse *_Nullable response,
                                                                       NSURL *_Nullable sourceURL);

NS_ASSUME_NONNULL_END
