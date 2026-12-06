#import <Foundation/Foundation.h>

#import "MGDownloadTypes.h"

@class MGGallerySaveMetadata;

NS_ASSUME_NONNULL_BEGIN

// Custom names for files that leave MartyGram (Photos, the share sheet, Files).
// The Gallery's own storage always keeps the MGFileNameForMedia layout: it reads
// the posted date and import attribution back out of those names.

FOUNDATION_EXPORT NSString *const kMGExportNamePartsKey;
FOUNDATION_EXPORT NSString *const kMGExportNameSeparatorKey;
FOUNDATION_EXPORT NSString *const kMGExportNameDateStyleKey;
FOUNDATION_EXPORT NSString *const kMGExportNamePhotosKey;
FOUNDATION_EXPORT NSString *const kMGExportNameShareKey;

/// Stable part identifiers, stored comma-separated under kMGExportNamePartsKey.
FOUNDATION_EXPORT NSString *const MGExportNamePartUsername;
FOUNDATION_EXPORT NSString *const MGExportNamePartSource;
FOUNDATION_EXPORT NSString *const MGExportNamePartPostedDate;
FOUNDATION_EXPORT NSString *const MGExportNamePartSavedDate;
FOUNDATION_EXPORT NSString *const MGExportNamePartPostID;

FOUNDATION_EXPORT NSArray<NSString *> *MGExportNameAllParts(void);
FOUNDATION_EXPORT NSArray<NSString *> *MGExportNameEnabledParts(void);
FOUNDATION_EXPORT void MGExportNameSetEnabledParts(NSArray<NSString *> *parts);
FOUNDATION_EXPORT NSString *MGExportNamePartTitle(NSString *part);

/// YES when the user turned custom names on for this destination.
FOUNDATION_EXPORT BOOL MGExportNamingAppliesToDestination(MGDownloadDestination destination);

/// The custom stem (no extension) for one file, built from the current settings.
/// `sourceFileName` is the file's current name: when it is a MartyGram-layout name
/// (a Gallery original) its save time and posted date are used, since metadata
/// rebuilt from a Gallery file carries neither. Returns nil when nothing usable
/// remains, so callers keep their default name.
FOUNDATION_EXPORT NSString *_Nullable MGExportFileNameStem(MGGallerySaveMetadata *_Nullable metadata,
                                                            NSString *_Nullable sourceFileName);

/// `stem` plus the configured separator and a 1-based position.
FOUNDATION_EXPORT NSString *MGExportFileNameAppendingIndex(NSString *stem, NSInteger position);

/// A path in `directory` named `stem.ext` that nothing else occupies, numbering
/// clashes (`stem_2.ext`). `ownPath` is the file being renamed, which may keep its slot.
FOUNDATION_EXPORT NSString *MGExportUniquePath(NSString *directory, NSString *stem, NSString *_Nullable extension, NSString *_Nullable ownPath);

/// For share sheets that hand out a file MartyGram keeps (a Gallery original): a link
/// or clone under the custom name in a temporary folder, or `fileURL` itself when
/// custom names are off for `destination` or the copy fails. Several files passed
/// together share one folder, so their names never clash.
FOUNDATION_EXPORT NSArray<NSURL *> *MGExportShareableFileURLs(NSArray<NSURL *> *fileURLs,
                                                              NSArray<MGGallerySaveMetadata *> *_Nullable metadata,
                                                              MGDownloadDestination destination);
FOUNDATION_EXPORT NSURL *MGExportShareableFileURL(NSURL *fileURL,
                                                   MGGallerySaveMetadata *_Nullable metadata,
                                                   MGDownloadDestination destination);

/// A sample name for the settings preview.
FOUNDATION_EXPORT NSString *MGExportFileNamePreview(void);

NS_ASSUME_NONNULL_END
