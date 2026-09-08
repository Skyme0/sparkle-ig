#import "MGImageFormat.h"

MGImageFormat MGImageFormatForData(NSData *data) {
    if (data.length < 4)
        return MGImageFormatUnknown;
    const unsigned char *bytes = data.bytes;
    if (data.length >= 6 && (!memcmp(bytes, "GIF87a", 6) || !memcmp(bytes, "GIF89a", 6))) {
        return MGImageFormatGIF;
    }
    if (data.length >= 12 && !memcmp(bytes, "RIFF", 4) && !memcmp(bytes + 8, "WEBP", 4)) {
        return MGImageFormatWebP;
    }
    if (data.length >= 8 && !memcmp(bytes, "\x89PNG\r\n\x1a\n", 8)) {
        return MGImageFormatPNG;
    }
    if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) {
        return MGImageFormatJPEG;
    }
    if (data.length >= 12 && !memcmp(bytes + 4, "ftyp", 4)) {
        return MGImageFormatMP4;
    }
    return MGImageFormatUnknown;
}

MGImageFormat MGImageFormatForFileURL(NSURL *fileURL) {
    if (!fileURL.isFileURL)
        return MGImageFormatUnknown;
    NSData *data = [NSData dataWithContentsOfURL:fileURL options:NSDataReadingMappedIfSafe error:nil];
    return MGImageFormatForData(data);
}

NSString *MGFileExtensionForImageFormat(MGImageFormat format) {
    switch (format) {
    case MGImageFormatJPEG:
        return @"jpg";
    case MGImageFormatPNG:
        return @"png";
    case MGImageFormatGIF:
        return @"gif";
    case MGImageFormatWebP:
        return @"webp";
    case MGImageFormatMP4:
        return @"mp4";
    default:
        return nil;
    }
}

NSString *MGMIMETypeForImageFormat(MGImageFormat format) {
    switch (format) {
    case MGImageFormatJPEG:
        return @"image/jpeg";
    case MGImageFormatPNG:
        return @"image/png";
    case MGImageFormatGIF:
        return @"image/gif";
    case MGImageFormatWebP:
        return @"image/webp";
    case MGImageFormatMP4:
        return @"video/mp4";
    default:
        return nil;
    }
}

NSString *MGFileExtensionForMediaResponse(NSData *data, NSURLResponse *response, NSURL *sourceURL) {
    NSString *detected = MGFileExtensionForImageFormat(MGImageFormatForData(data));
    if (detected.length)
        return detected;

    NSString *mime = response.MIMEType.lowercaseString;
    NSDictionary *mimeExtensions = @{
        @"image/gif" : @"gif",
        @"image/webp" : @"webp",
        @"image/jpeg" : @"jpg",
        @"image/jpg" : @"jpg",
        @"image/png" : @"png",
        @"video/mp4" : @"mp4",
    };
    NSString *fromMIME = mimeExtensions[mime];
    if (fromMIME.length)
        return fromMIME;

    NSString *suggested = response.suggestedFilename.pathExtension.lowercaseString;
    if (suggested.length)
        return suggested;
    return sourceURL.pathExtension.lowercaseString;
}
