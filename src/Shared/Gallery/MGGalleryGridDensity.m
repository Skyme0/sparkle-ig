#import "MGGalleryGridDensity.h"

NSString *const kMGGalleryGridColumnsKey = @"gallery_grid_columns";
NSString *const kMGGalleryGridPinchDisabledKey = @"gallery_grid_pinch_disabled";
NSString *const kMGGalleryGridShowSourceUsernameDisabledKey = @"gallery_grid_show_source_username_disabled";
NSString *const kMGGalleryFolderBarPinDisabledKey = @"gallery_folder_bar_pin_disabled";
NSString *const kMGGalleryFlatBrowsingKey = @"gallery_flat_browsing";
NSString *const kMGGalleryGridControlsChangedNotification = @"MGGalleryGridControlsPreferenceChanged";
NSString *const kMGGalleryBrowsingScopeChangedNotification = @"MGGalleryBrowsingScopePreferenceChanged";

BOOL MGGalleryFolderBarPinned(void) {
    return ![[NSUserDefaults standardUserDefaults] boolForKey:kMGGalleryFolderBarPinDisabledKey];
}

NSInteger const kMGGalleryGridColumnsDefault = 3;
NSInteger const kMGGalleryGridColumnsMin = 2;
NSInteger const kMGGalleryGridColumnsMax = 5;

// Allowed densities, clamped from pinch.
static NSInteger const kColumnChoices[] = {2, 3, 5};
static NSUInteger const kColumnChoicesCount = sizeof(kColumnChoices) / sizeof(kColumnChoices[0]);

static NSInteger MGClampColumns(NSInteger columns) {
    return MAX(kMGGalleryGridColumnsMin, MIN(kMGGalleryGridColumnsMax, columns));
}

NSInteger MGGalleryGridColumns(void) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSInteger stored = [d objectForKey:kMGGalleryGridColumnsKey] ? [d integerForKey:kMGGalleryGridColumnsKey] : kMGGalleryGridColumnsDefault;
    return MGClampColumns(stored);
}

void MGGalleryGridSetColumns(NSInteger columns) {
    [[NSUserDefaults standardUserDefaults] setInteger:MGClampColumns(columns) forKey:kMGGalleryGridColumnsKey];
}

static NSUInteger MGColumnChoiceIndex(NSInteger columns) {
    for (NSUInteger i = 0; i < kColumnChoicesCount; i++) {
        if (kColumnChoices[i] == columns)
            return i;
    }
    return 1; // default to the index of "3"
}

NSInteger MGGalleryGridColumnsAdjacent(NSInteger columns, BOOL largerCells) {
    NSUInteger index = MGColumnChoiceIndex(columns);
    if (largerCells) {
        // Fewer columns -> larger cells.
        return index > 0 ? kColumnChoices[index - 1] : columns;
    }
    return index + 1 < kColumnChoicesCount ? kColumnChoices[index + 1] : columns;
}
