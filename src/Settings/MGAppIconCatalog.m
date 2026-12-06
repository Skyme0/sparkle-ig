#import "MGAppIconCatalog.h"
#import "MGStrings.h"

static NSString *const kMGAppIconPrimaryIdentifier = @"";
static NSString *const kMGAppIconSelectionDefaultsKey = @"general_app_icon_identifier";

@implementation MGAppIconItem
@end

static NSString *MGAppIconDisplayNameFromIdentifier(NSString *identifier, BOOL primary) {
    if (primary || identifier.length == 0) {
        return MGL(@"MENU_DEFAULT");
    }

    NSMutableString *displayName = [[identifier stringByReplacingOccurrencesOfString:@"_" withString:@" "] mutableCopy];
    [displayName replaceOccurrencesOfString:@"-" withString:@" " options:0 range:NSMakeRange(0, displayName.length)];
    [displayName replaceOccurrencesOfString:@"AppIcon" withString:@"" options:NSCaseInsensitiveSearch range:NSMakeRange(0, displayName.length)];
    [displayName replaceOccurrencesOfString:@"Icon" withString:@"" options:NSCaseInsensitiveSearch range:NSMakeRange(0, displayName.length)];
    NSString *trimmed = [displayName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length > 0 ? trimmed.capitalizedString : identifier;
}

static NSArray<NSString *> *MGAppIconFilesFromDictionary(NSDictionary *dictionary) {
    NSMutableArray<NSString *> *iconFiles = [NSMutableArray array];
    NSString *iconName = dictionary[@"CFBundleIconName"];
    if ([iconName isKindOfClass:[NSString class]] && iconName.length > 0) {
        [iconFiles addObject:iconName];
    }

    NSArray *files = dictionary[@"CFBundleIconFiles"];
    if (![files isKindOfClass:[NSArray class]]) {
        return iconFiles;
    }

    for (id value in files) {
        if (![value isKindOfClass:[NSString class]])
            continue;
        NSString *file = [(NSString *)value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (file.length > 0 && ![iconFiles containsObject:file]) {
            [iconFiles addObject:file];
        }
    }
    return iconFiles;
}

static MGAppIconItem *MGAppIconItemFromDictionary(NSString *identifier, NSDictionary *dictionary, BOOL primary) {
    MGAppIconItem *item = [[MGAppIconItem alloc] init];
    item.identifier = primary ? kMGAppIconPrimaryIdentifier : (identifier ?: @"");
    item.displayName = MGAppIconDisplayNameFromIdentifier(identifier, primary);
    item.iconFiles = MGAppIconFilesFromDictionary(dictionary);
    item.isPrimary = primary;
    return item;
}

static NSArray<NSDictionary *> *MGAppIconIconDictionaries(void) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSMutableArray<NSDictionary *> *dictionaries = [NSMutableArray array];
    NSDictionary *icons = info[@"CFBundleIcons"];
    if ([icons isKindOfClass:[NSDictionary class]]) {
        [dictionaries addObject:icons];
    }

    NSDictionary *ipadIcons = info[@"CFBundleIcons~ipad"];
    if ([ipadIcons isKindOfClass:[NSDictionary class]]) {
        [dictionaries addObject:ipadIcons];
    }
    return dictionaries;
}

static UIImage *MGAppIconImageNamed(NSString *name) {
    if (name.length == 0)
        return nil;

    NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithObject:name];
    if ([name.pathExtension caseInsensitiveCompare:@"png"] != NSOrderedSame) {
        [candidates addObject:[name stringByAppendingPathExtension:@"png"]];
    }

    for (NSString *candidate in candidates) {
        UIImage *image = [UIImage imageNamed:candidate inBundle:NSBundle.mainBundle compatibleWithTraitCollection:nil];
        if (image)
            return image;

        NSString *resourceName = candidate.stringByDeletingPathExtension;
        NSString *extension = candidate.pathExtension.length > 0 ? candidate.pathExtension : nil;
        NSString *path = [NSBundle.mainBundle pathForResource:resourceName ofType:extension];
        if (path.length > 0) {
            image = [UIImage imageWithContentsOfFile:path];
            if (image)
                return image;
        }
    }

    return nil;
}

@implementation MGAppIconCatalog

+ (NSArray<MGAppIconItem *> *)availableAppIcons {
    NSMutableArray<MGAppIconItem *> *items = [NSMutableArray array];
    NSArray<NSDictionary *> *iconDictionaries = MGAppIconIconDictionaries();

    NSDictionary *primary = iconDictionaries.firstObject[@"CFBundlePrimaryIcon"];
    if ([primary isKindOfClass:[NSDictionary class]]) {
        [items addObject:MGAppIconItemFromDictionary(@"", primary, YES)];
    } else {
        MGAppIconItem *fallback = [[MGAppIconItem alloc] init];
        fallback.identifier = kMGAppIconPrimaryIdentifier;
        fallback.displayName = MGL(@"MENU_DEFAULT");
        fallback.iconFiles = @[ @"Prod60x60", @"Icon-60-Prod", @"Prod" ];
        fallback.isPrimary = YES;
        [items addObject:fallback];
    }

    NSMutableDictionary<NSString *, NSDictionary *> *mergedAlternates = [NSMutableDictionary dictionary];
    for (NSDictionary *icons in iconDictionaries) {
        NSDictionary *alternates = icons[@"CFBundleAlternateIcons"];
        if (![alternates isKindOfClass:[NSDictionary class]])
            continue;
        for (NSString *identifier in alternates) {
            NSDictionary *dictionary = alternates[identifier];
            if (![dictionary isKindOfClass:[NSDictionary class]])
                continue;
            if (!mergedAlternates[identifier]) {
                mergedAlternates[identifier] = dictionary;
            }
        }
    }

    NSArray<NSString *> *sortedKeys = [[mergedAlternates allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    for (NSString *identifier in sortedKeys) {
        [items addObject:MGAppIconItemFromDictionary(identifier, mergedAlternates[identifier], NO)];
    }

    return items;
}

+ (NSString *)currentAppIconIdentifier {
    // UIApplication.alternateIconName is unreliable on re-signed / injected
    // builds: it frequently reports nil even while an alternate icon is active
    // (the setter still works). So we trust our own persisted record first and
    // only fall back to the system value when we have nothing stored.
    NSString *stored = [self storedSelectedIdentifier];
    if (stored != nil) {
        // Validate against what's actually installable; if the stored icon no
        // longer exists in the bundle, drop back to the system value.
        if (stored.length == 0 || [self appIconWithIdentifier:stored] != nil) {
            return stored.length > 0 ? stored : kMGAppIconPrimaryIdentifier;
        }
    }

    NSString *alternateIconName = UIApplication.sharedApplication.alternateIconName;
    return alternateIconName.length > 0 ? alternateIconName : kMGAppIconPrimaryIdentifier;
}

+ (NSString *)storedSelectedIdentifier {
    id value = [[NSUserDefaults standardUserDefaults] objectForKey:kMGAppIconSelectionDefaultsKey];
    if (![value isKindOfClass:[NSString class]])
        return nil;
    // The dark and neutral MartyGram icons were folded into the single MartyGram
    // icon, which follows the system appearance itself.
    if ([value isEqualToString:@"martygram-dark"] || [value isEqualToString:@"martygram-neutral"])
        return @"martygram";
    return value;
}

+ (void)setStoredSelectedIdentifier:(NSString *)identifier {
    [[NSUserDefaults standardUserDefaults] setObject:(identifier ?: kMGAppIconPrimaryIdentifier)
                                              forKey:kMGAppIconSelectionDefaultsKey];
}

+ (MGAppIconItem *)currentAppIcon {
    return [self appIconWithIdentifier:[self currentAppIconIdentifier]];
}

+ (void)applyStoredIconIfNeeded {
    if (!UIApplication.sharedApplication.supportsAlternateIcons)
        return;

    NSString *stored = [self storedSelectedIdentifier];
    if (stored == nil)
        return; // nothing imported / never chosen

    // Resolve whether the stored identifier is the primary icon (which maps to
    // a nil alternate name). Fall back to the primary-identifier constant if the
    // icon isn't in the catalog.
    MGAppIconItem *item = [self appIconWithIdentifier:stored];
    BOOL isPrimary = item ? item.isPrimary : (stored.length == 0 || [stored isEqualToString:kMGAppIconPrimaryIdentifier]);
    NSString *desiredAlternateName = isPrimary ? nil : stored;

    NSString *currentAlternateName = UIApplication.sharedApplication.alternateIconName;
    BOOL alreadyApplied = (desiredAlternateName == nil)
                              ? (currentAlternateName.length == 0)
                              : [desiredAlternateName isEqualToString:currentAlternateName];
    if (alreadyApplied)
        return;

    dispatch_async(dispatch_get_main_queue(), ^{
        // Best-effort: if the alternate icon can't be applied (e.g. the icon
        // asset isn't in this build) the stored pref still reflects the import.
        [self setSystemAlternateIconName:desiredAlternateName completion:nil];
    });
}

// Main thread only, like UIApplication's icon API. The guard hook runs inside
// the UIApplication call, so the depth is still raised when it checks.
static NSInteger sMGOwnedIconWriteDepth;

+ (void)setSystemAlternateIconName:(NSString *)name completion:(void (^)(NSError *))completion {
    sMGOwnedIconWriteDepth++;
    [UIApplication.sharedApplication setAlternateIconName:name completionHandler:completion];
    sMGOwnedIconWriteDepth--;
}

+ (BOOL)isPerformingOwnedIconWrite {
    return sMGOwnedIconWriteDepth > 0;
}

+ (MGAppIconItem *)appIconWithIdentifier:(NSString *)identifier {
    NSString *resolvedIdentifier = identifier.length > 0 ? identifier : kMGAppIconPrimaryIdentifier;
    for (MGAppIconItem *item in [self availableAppIcons]) {
        if ([item.identifier isEqualToString:resolvedIdentifier]) {
            return item;
        }
    }
    return nil;
}

+ (NSArray<UIImage *> *)appearancePreviewImagesForAppIcon:(MGAppIconItem *)item {
    if (item.isPrimary || item.identifier.length == 0)
        return nil;

    // The default preview carries a light and a dark variant; pull both out
    // explicitly instead of letting the current appearance pick one.
    NSString *base = [@"MGAppIconPreview-" stringByAppendingString:item.identifier];
    UIImage *image = MGAppIconImageNamed(base);
    if (!image.imageAsset)
        return nil;
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    for (NSNumber *style in @[ @(UIUserInterfaceStyleLight), @(UIUserInterfaceStyleDark) ]) {
        UITraitCollection *traits = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
            UIScreen.mainScreen.traitCollection,
            [UITraitCollection traitCollectionWithUserInterfaceStyle:style.integerValue]
        ]];
        UIImage *variant = [image.imageAsset imageWithTraitCollection:traits];
        if (!variant.CGImage)
            return nil;
        // Rewrap the bitmap: an image still tied to its asset is re-resolved
        // by the image view for the current appearance.
        [images addObject:[UIImage imageWithCGImage:variant.CGImage scale:variant.scale orientation:variant.imageOrientation]];
    }

    // The clear look stays tied to its asset so it follows the appearance.
    UIImage *clear = MGAppIconImageNamed([base stringByAppendingString:@"-Clear"]);
    if (!clear)
        return nil;
    [images addObject:clear];
    return images;
}

+ (UIImage *)imageForAppIcon:(MGAppIconItem *)item {
    // Icon Composer icons are icon stacks, which UIImage cannot load; the build
    // renders an appearance-aware preview beside each one.
    if (!item.isPrimary) {
        UIImage *preview = MGAppIconImageNamed([@"MGAppIconPreview-" stringByAppendingString:item.identifier]);
        if (preview)
            return preview;
    }

    NSArray *files = item.iconFiles;
    for (NSString *file in [files reverseObjectEnumerator]) {
        UIImage *image = MGAppIconImageNamed(file);
        if (image)
            return image;
    }

    if (item.isPrimary) {
        for (NSString *fallback in @[ @"Prod", @"Prod60x60", @"Icon-60-Prod" ]) {
            UIImage *image = MGAppIconImageNamed(fallback);
            if (image)
                return image;
        }
    }

    return nil;
}

@end
