#import "MGNewBadges.h"

#import <objc/runtime.h>

#import "MGStrings.h"
#import "../Shared/UI/MGFont.h"
#import "../Tweak.h"
#import "../Utils.h"
#import "MGSettingsViewController.h"

NSString *const kMGPrefSettingsNewBadges = @"tools_settings_new_badges";
NSNotificationName const MGNewBadgesDidChangeNotification = @"MGNewBadgesDidChangeNotification";

// Device-global UI state, like app_first_run: { row identifier : version it was new in }.
// Keyed by version too, so a row re-tagged for a later release badges again.
static NSString *const kMGNewBadgesSeenKey = @"app_settings_new_badges_seen";

typedef NS_ENUM(NSInteger, MGNewBadgesMode) {
    MGNewBadgesModeUntilSeen,
    MGNewBadgesModeKeep,
    MGNewBadgesModeOff,
};

static MGNewBadgesMode MGNewBadgesCurrentMode(void) {
    NSString *mode = [MGUtils getStringPref:kMGPrefSettingsNewBadges];
    if ([mode isEqualToString:@"off"])
        return MGNewBadgesModeOff;
    if ([mode isEqualToString:@"keep"])
        return MGNewBadgesModeKeep;
    return MGNewBadgesModeUntilSeen;
}

// major * 1000 + minor of "v1.7.0" / "1.7"; -1 when unparseable.
static NSInteger MGNewBadgeVersionFamily(NSString *version) {
    if (![version isKindOfClass:[NSString class]])
        return -1;
    NSString *trimmed = [version hasPrefix:@"v"] ? [version substringFromIndex:1] : version;
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"."];
    if (parts.count < 2)
        return -1;
    return parts[0].integerValue * 1000 + parts[1].integerValue;
}

static BOOL MGNewBadgeVersionIsCurrent(NSString *version) {
    NSInteger family = MGNewBadgeVersionFamily(version);
    // Later than the installed version only happens on dev builds of the next release.
    return family >= 0 && family >= MGNewBadgeVersionFamily(MGVersionString);
}

static NSString *MGNewBadgeIdentifier(MGSetting *setting) {
    return setting.addedBadgeIdentifier.length ? setting.addedBadgeIdentifier : setting.defaultsKey;
}

static NSDictionary<NSString *, NSString *> *MGNewBadgesSeen(void) {
    NSDictionary *seen = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kMGNewBadgesSeenKey];
    return [seen isKindOfClass:[NSDictionary class]] ? seen : @{};
}

NSDictionary<NSString *, NSString *> *MGNewBadgeItemVersions(void) {
    // Items on custom pages, which are not MGSetting rows: { identifier : version }.
    // The page draws its own badge with MGNewBadgeItemIsNew and marks it seen with
    // MGNewBadgesMarkItemsSeen; the row that opens the page lists the identifier
    // in `addedContentItems` so the dot leads there.
    return @{
        @"profile_analyzer_auto_refresh" : @"v1.7.0",
        @"tab_bar_hold_shortcuts" : @"v1.7.0",
        @"interface_native_tab_bar" : @"v1.7.0",
        MGNewBadgeActionItemIdentifier(MGActionButtonSourceStories, kMGActionCopyLink) : @"v1.7.0",
    };
}

NSString *MGNewBadgeActionItemIdentifier(MGActionButtonSource source, NSString *actionIdentifier) {
    return [NSString stringWithFormat:@"action.%ld.%@", (long)source, actionIdentifier];
}

NSArray<NSString *> *MGNewBadgeActionItemsForSource(MGActionButtonSource source) {
    NSString *prefix = [NSString stringWithFormat:@"action.%ld.", (long)source];
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (NSString *identifier in MGNewBadgeItemVersions()) {
        if ([identifier hasPrefix:prefix])
            [items addObject:identifier];
    }
    return items;
}

MGSetting *MGSettingMarkedNew(MGSetting *setting, NSString *version) {
    setting.addedInVersion = version;
    return setting;
}

MGSetting *MGSettingMarkedNewWithID(MGSetting *setting, NSString *version, NSString *identifier) {
    setting.addedInVersion = version;
    setting.addedBadgeIdentifier = identifier;
    return setting;
}

static BOOL MGSettingIsShowable(MGSetting *setting) {
    if (setting.hiddenProvider && setting.hiddenProvider())
        return NO;
    return YES;
}

static BOOL MGIdentifierIsNew(NSString *identifier, NSString *version, MGNewBadgesMode mode, NSDictionary<NSString *, NSString *> *seen) {
    if (identifier.length == 0 || version.length == 0 || !MGNewBadgeVersionIsCurrent(version))
        return NO;
    if (mode == MGNewBadgesModeKeep)
        return YES;
    return ![seen[identifier] isEqual:version];
}

static BOOL MGSettingRowIsNew(MGSetting *setting, MGNewBadgesMode mode, NSDictionary<NSString *, NSString *> *seen) {
    return MGIdentifierIsNew(MGNewBadgeIdentifier(setting), setting.addedInVersion, mode, seen);
}

static BOOL MGSectionsContainNew(NSArray *sections, MGNewBadgesMode mode, NSDictionary<NSString *, NSString *> *seen, NSUInteger depth);
static char kMGNewBadgeSearchSectionsKey;

// Whether anything behind this row (its own page, or a custom page it opens) is new.
static BOOL MGSettingContainsNew(MGSetting *setting, MGNewBadgesMode mode, NSDictionary<NSString *, NSString *> *seen, NSUInteger depth) {
    NSDictionary<NSString *, NSString *> *items = MGNewBadgeItemVersions();
    for (NSString *identifier in setting.addedContentItems) {
        if (MGIdentifierIsNew(identifier, items[identifier], mode, seen))
            return YES;
    }
    if (setting.navSections.count)
        return MGSectionsContainNew(setting.navSections, mode, seen, depth + 1);
    // A settings page subclass pushed as a view controller: its rows are built at init.
    if ([setting.navViewController isKindOfClass:[MGSettingsViewController class]])
        return MGSectionsContainNew(((MGSettingsViewController *)setting.navViewController).sections, mode, seen, depth + 1);
    // A custom page that leads to settings (Downloads opens its history first) exposes
    // them for search; built once per row, since the provider makes fresh pages.
    if (setting.searchSectionsProvider) {
        NSArray *sections = objc_getAssociatedObject(setting, &kMGNewBadgeSearchSectionsKey);
        if (!sections) {
            sections = setting.searchSectionsProvider() ?: @[];
            objc_setAssociatedObject(setting, &kMGNewBadgeSearchSectionsKey, sections, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return MGSectionsContainNew(sections, mode, seen, depth + 1);
    }
    return NO;
}

static BOOL MGSectionsContainNew(NSArray *sections, MGNewBadgesMode mode, NSDictionary<NSString *, NSString *> *seen, NSUInteger depth) {
    if (depth > 8 || ![sections isKindOfClass:[NSArray class]])
        return NO;
    for (NSDictionary *section in sections) {
        if (![section isKindOfClass:[NSDictionary class]])
            continue;
        NSArray *rows = section[@"rows"];
        if (![rows isKindOfClass:[NSArray class]])
            continue;
        for (MGSetting *row in rows) {
            if (![row isKindOfClass:[MGSetting class]] || !MGSettingIsShowable(row))
                continue;
            if (MGSettingRowIsNew(row, mode, seen) || MGSettingContainsNew(row, mode, seen, depth))
                return YES;
        }
    }
    return NO;
}

MGNewBadgeState MGNewBadgeStateForSetting(MGSetting *setting) {
    MGNewBadgesMode mode = MGNewBadgesCurrentMode();
    if (mode == MGNewBadgesModeOff || ![setting isKindOfClass:[MGSetting class]])
        return MGNewBadgeStateNone;
    NSDictionary *seen = mode == MGNewBadgesModeUntilSeen ? MGNewBadgesSeen() : @{};
    if (MGSettingRowIsNew(setting, mode, seen))
        return MGNewBadgeStateRow;
    if (MGSettingContainsNew(setting, mode, seen, 0))
        return MGNewBadgeStateContainsNew;
    return MGNewBadgeStateNone;
}

BOOL MGNewBadgeSectionsContainNew(NSArray *sections) {
    MGNewBadgesMode mode = MGNewBadgesCurrentMode();
    if (mode == MGNewBadgesModeOff)
        return NO;
    NSDictionary *seen = mode == MGNewBadgesModeUntilSeen ? MGNewBadgesSeen() : @{};
    return MGSectionsContainNew(sections, mode, seen, 0);
}

BOOL MGNewBadgeItemIsNew(NSString *identifier) {
    MGNewBadgesMode mode = MGNewBadgesCurrentMode();
    if (mode == MGNewBadgesModeOff)
        return NO;
    NSDictionary *seen = mode == MGNewBadgesModeUntilSeen ? MGNewBadgesSeen() : @{};
    return MGIdentifierIsNew(identifier, MGNewBadgeItemVersions()[identifier], mode, seen);
}

static void MGNewBadgesStoreSeen(NSDictionary<NSString *, NSString *> *entries, id sender) {
    if (entries.count == 0 || MGNewBadgesCurrentMode() != MGNewBadgesModeUntilSeen)
        return;

    NSMutableDictionary<NSString *, NSString *> *seen = [NSMutableDictionary dictionary];
    // Drop entries from releases that no longer badge, so the store stays small.
    [MGNewBadgesSeen() enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *version, BOOL *stop) {
        if ([key isKindOfClass:[NSString class]] && MGNewBadgeVersionIsCurrent(version))
            seen[key] = version;
    }];

    __block BOOL changed = NO;
    [entries enumerateKeysAndObjectsUsingBlock:^(NSString *identifier, NSString *version, BOOL *stop) {
        if (identifier.length && version.length && ![seen[identifier] isEqual:version]) {
            seen[identifier] = version;
            changed = YES;
        }
    }];
    if (!changed)
        return;

    [[NSUserDefaults standardUserDefaults] setObject:seen forKey:kMGNewBadgesSeenKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGNewBadgesDidChangeNotification object:sender];
}

void MGNewBadgesMarkSeen(NSArray<MGSetting *> *settings, id sender) {
    NSMutableDictionary<NSString *, NSString *> *entries = [NSMutableDictionary dictionary];
    for (MGSetting *setting in settings) {
        NSString *identifier = MGNewBadgeIdentifier(setting);
        if (identifier.length && setting.addedInVersion.length)
            entries[identifier] = setting.addedInVersion;
    }
    MGNewBadgesStoreSeen(entries, sender);
}

void MGNewBadgesMarkItemsSeen(NSArray<NSString *> *identifiers, id sender) {
    NSDictionary<NSString *, NSString *> *items = MGNewBadgeItemVersions();
    NSMutableDictionary<NSString *, NSString *> *entries = [NSMutableDictionary dictionary];
    for (NSString *identifier in identifiers) {
        if (items[identifier])
            entries[identifier] = items[identifier];
    }
    MGNewBadgesStoreSeen(entries, sender);
}

// MARK: - Drawing

static UIImage *MGNewBadgePillImage(UIFont *titleFont, UITraitCollection *traits) {
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSCache new];
    });

    NSString *text = MGL(@"SETTINGS_ROW_NEW_BADGE_TEXT");
    UIFont *probe = [MGFont fontForStyle:MGFontStyleBadge weight:UIFontWeightBold];
    NSString *cacheKey = [NSString stringWithFormat:@"pill|%@|%@|%.1f|%ld", text, probe.fontName, probe.pointSize, (long)traits.userInterfaceStyle];
    UIImage *cached = [cache objectForKey:cacheKey];
    if (cached)
        return cached;

    // MartyGram's pill size; follows the chosen font and Dynamic Type like other pills.
    UIFont *font = [MGFont fontForStyle:MGFontStyleBadge weight:UIFontWeightBold];
    NSDictionary *attributes = @{
        NSFontAttributeName : font,
        NSForegroundColorAttributeName : UIColor.whiteColor,
        NSKernAttributeName : @(0.3),
    };
    CGSize textSize = [text sizeWithAttributes:attributes];
    CGFloat horizontalInset = round(font.pointSize * 0.55);
    CGFloat verticalInset = round(font.pointSize * 0.22);
    CGSize size = CGSizeMake(ceil(textSize.width) + horizontalInset * 2.0, ceil(textSize.height) + verticalInset * 2.0);
    UIColor *fill = [[MGUtils MGColor_InstagramBlue] resolvedColorWithTraitCollection:traits];

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:traits];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [fill setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:size.height / 2.0] fill];
        [text drawAtPoint:CGPointMake(horizontalInset, verticalInset) withAttributes:attributes];
    }];
    image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:image forKey:cacheKey];
    return image;
}

static UIImage *MGNewBadgeDotImage(UIFont *titleFont, UITraitCollection *traits) {
    CGFloat diameter = MAX(7.0, round(titleFont.pointSize * 0.45));
    UIColor *fill = [[MGUtils MGColor_InstagramBlue] resolvedColorWithTraitCollection:traits];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:traits];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter) format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [fill setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, diameter, diameter)] fill];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

NSAttributedString *MGNewBadgeAttributedTitle(NSString *title, UIFont *font, UIColor *color, MGNewBadgeState state, UITraitCollection *traits) {
    NSDictionary *attributes = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:title ?: @"" attributes:attributes];
    if (state == MGNewBadgeStateNone)
        return result;

    UIImage *image = state == MGNewBadgeStateRow ? MGNewBadgePillImage(font, traits) : MGNewBadgeDotImage(font, traits);
    NSTextAttachment *attachment = [NSTextAttachment new];
    attachment.image = image;
    // Centered on the capitals of the title.
    attachment.bounds = CGRectMake(0, round((font.capHeight - image.size.height) / 2.0), image.size.width, image.size.height);

    // A no-break space keeps the badge on the same line as the title's last word.
    [result appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:attributes]];
    [result appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
    return result;
}

UIImage *MGNewBadgeIconWithDot(UIImage *icon, UIColor *iconColor, UITraitCollection *traits) {
    if (!icon)
        return icon;
    UIColor *resolvedIconColor = [iconColor resolvedColorWithTraitCollection:traits];
    UIColor *fill = [[MGUtils MGColor_InstagramBlue] resolvedColorWithTraitCollection:traits];
    CGSize size = icon.size;
    CGFloat diameter = MAX(7.0, round(size.width * 0.3));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat formatForTraitCollection:traits];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *tinted = [icon imageWithTintColor:resolvedIconColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [tinted drawInRect:CGRectMake(0, 0, size.width, size.height)];
        CGRect dot = CGRectMake(size.width - diameter, 0, diameter, diameter);
        // Clear a ring around the dot so it reads against the glyph.
        CGContextSetBlendMode(context.CGContext, kCGBlendModeClear);
        [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(dot, -1.5, -1.5)] fill];
        CGContextSetBlendMode(context.CGContext, kCGBlendModeNormal);
        [fill setFill];
        [[UIBezierPath bezierPathWithOvalInRect:dot] fill];
    }];
    return [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

NSString *MGNewBadgeAccessibilityText(MGNewBadgeState state) {
    switch (state) {
    case MGNewBadgeStateRow:
        return MGL(@"SETTINGS_ROW_NEW_BADGE_ACCESSIBILITY");
    case MGNewBadgeStateContainsNew:
        return MGL(@"SETTINGS_ROW_CONTAINS_NEW_ACCESSIBILITY");
    case MGNewBadgeStateNone:
        return @"";
    }
    return @"";
}
