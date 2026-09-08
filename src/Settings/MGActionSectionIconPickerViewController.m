#import "MGStrings.h"
#import "MGActionSectionIconPickerViewController.h"

#import "../AssetUtils.h"
#import "../Shared/ActionButton/MGActionDescriptor.h"
#import "MGIconPickerViewController.h"
#import "MGInstagramIconCatalog.h"

@interface MGActionSectionIconPickerViewController ()
@property (nonatomic, copy) NSString *selectedIconName;
@property (nonatomic, copy) NSString *selectedCanonicalName;
@property (nonatomic, copy) void (^onSelect)(NSString *iconName);
@end

@implementation MGActionSectionIconPickerViewController

- (instancetype)initWithSelectedIconName:(NSString *)selectedIconName
                                onSelect:(void (^)(NSString *iconName))onSelect {
    self = [super init];
    if (self) {
        _selectedIconName = [selectedIconName copy] ?: @"more";
        _selectedCanonicalName = [[self class] canonicalNameForIconName:_selectedIconName];
        _onSelect = [onSelect copy];
        self.title = MGL(@"SETTINGS_ACTION_SECTION_ICON_PICKER_SECTION_ICON_TEXT");
    }
    return self;
}

// Maps any stored icon name (a shorthand alias like "carousel"/"action", or a
// raw "ig_icon_*" catalog name) to the canonical catalog name actually rendered,
// so a selection made via the old shorthand "Shortcuts" list still highlights the
// matching real icon in the unified Instagram list.
+ (NSString *)canonicalNameForIconName:(NSString *)iconName {
    if (iconName.length == 0)
        return @"";
    NSString *resolved = [MGAssetUtils resolvedInstagramIconNameForName:iconName];
    return resolved.length > 0 ? resolved : iconName;
}

#pragma mark - MGIconPickerViewController

- (MGIconPickerCellStyle)cellStyle {
    return MGIconPickerCellStyleGlyph;
}
- (NSString *)searchPlaceholder {
    return MGL(@"SETTINGS_ACTION_SECTION_ICON_PICKER_SEARCH_ICONS_TEXT");
}

- (NSArray<MGIconPickerSection *> *)buildSections {
    NSMutableArray<MGIconPickerItem *> *items = [NSMutableArray array];
    for (NSString *iconName in [MGInstagramIconCatalog availableInstagramIconNames]) {
        NSString *title = [MGInstagramIconCatalog displayNameForIconName:iconName];
        NSString *search = [NSString stringWithFormat:@"%@ %@", [MGInstagramIconCatalog searchTextForIconName:iconName], [title lowercaseString]];
        [items addObject:[MGIconPickerItem itemWithIdentifier:iconName title:title searchText:search]];
    }
    return @[ [MGIconPickerSection sectionWithTitle:nil items:items] ];
}

- (UIImage *)imageForItem:(MGIconPickerItem *)item {
    return [MGAssetUtils instagramIconNamed:item.identifier
                                   pointSize:28.0
                                      source:[MGInstagramIconCatalog isInstagramBundleIconName:item.identifier] ? MGAssetCatalogSourceFBSharedFramework : MGAssetCatalogSourceAutomatic
                               renderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (BOOL)isSelectedItem:(MGIconPickerItem *)item {
    if (self.selectedCanonicalName.length == 0)
        return NO;
    if ([item.identifier isEqualToString:self.selectedIconName])
        return YES;
    return [[[self class] canonicalNameForIconName:item.identifier] isEqualToString:self.selectedCanonicalName];
}

- (void)didSelectItem:(MGIconPickerItem *)item {
    self.selectedIconName = item.identifier;
    self.selectedCanonicalName = [[self class] canonicalNameForIconName:item.identifier];
    if (self.onSelect)
        self.onSelect(item.identifier);
    [self refreshSelectionHighlight];
    [self.navigationController popViewControllerAnimated:YES];
}

@end
