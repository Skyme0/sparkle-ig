#import "../Shared/UI/MGSafeAreaLayout.h"
#import "MGStrings.h"
#import "MGAppIconPickerViewController.h"

#import <errno.h>

#import "../AssetUtils.h"
#import "../Shared/UI/MGIGAlertPresenter.h"
#import "../Shared/UI/MGNotificationCenter.h"
#import "../Utils.h"
#import "MGAppIconCatalog.h"

@interface MGAppIconPickerViewController ()
@property (nonatomic, copy) void (^onSelect)(NSString *identifier);

- (void)mg_setAlternateIconName:(NSString *)name
                         attempt:(NSInteger)attempt
                     maxAttempts:(NSInteger)maxAttempts
                      completion:(void (^)(NSError *error))completion;
@end

@implementation MGAppIconPickerViewController

- (instancetype)initWithSelectedIdentifier:(NSString *)selectedIdentifier
                                  onSelect:(void (^)(NSString *identifier))onSelect {
    self = [super init];
    if (self) {
        self.selectedIdentifier = [selectedIdentifier copy] ?: @"";
        _onSelect = [onSelect copy];
        self.title = MGL(@"GENERAL_GENERAL_APP_ICON_TITLE");
    }
    return self;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // The icon can change underneath us (or fail silently); resync from the system.
    self.selectedIdentifier = [MGAppIconCatalog currentAppIconIdentifier];
    [self refreshSelectionHighlight];
}

#pragma mark - MGIconPickerViewController

- (MGIconPickerCellStyle)cellStyle {
    return MGIconPickerCellStyleAppIcon;
}
- (NSInteger)columnCountForWidth:(CGFloat)width {
    return MGAdaptiveColumnCount(3, width);
}

- (NSArray<MGIconPickerSection *> *)buildSections {
    // Icons that restyle themselves with the system appearance get a row each,
    // previewing their looks, above the grid of Instagram's single-image icons.
    NSArray<NSString *> *appearanceTitles = @[
        MGL(@"SETTINGS_APP_ICON_PICKER_APPEARANCE_DEFAULT_LABEL"),
        MGL(@"SETTINGS_APP_ICON_PICKER_APPEARANCE_DARK_LABEL"),
        MGL(@"SETTINGS_APP_ICON_PICKER_APPEARANCE_CLEAR_LABEL")
    ];
    NSMutableArray<MGIconPickerSection *> *sections = [NSMutableArray array];
    NSMutableArray<MGIconPickerItem *> *items = [NSMutableArray array];
    for (MGAppIconItem *icon in [MGAppIconCatalog availableAppIcons]) {
        NSString *search = [NSString stringWithFormat:@"%@ %@ %@",
                                                      icon.identifier ?: @"", icon.displayName ?: @"", [icon.iconFiles componentsJoinedByString:@" "]];
        MGIconPickerItem *item = [MGIconPickerItem itemWithIdentifier:icon.identifier ?: @""
                                                                  title:icon.displayName
                                                             searchText:search];
        item.userInfo = icon;

        NSArray<UIImage *> *previews = [MGAppIconCatalog appearancePreviewImagesForAppIcon:icon];
        if (previews.count == appearanceTitles.count) {
            item.previewImages = previews;
            item.previewTitles = appearanceTitles;
            [sections addObject:[MGIconPickerSection sectionWithTitle:icon.displayName items:@[ item ]]];
            continue;
        }
        [items addObject:item];
    }

    NSString *gridTitle = sections.count > 0 ? MGL(@"ABOUT_INFORMATION_INSTAGRAM_TITLE") : nil;
    [sections addObject:[MGIconPickerSection sectionWithTitle:gridTitle items:items]];
    return sections;
}

- (UIImage *)imageForItem:(MGIconPickerItem *)item {
    MGAppIconItem *icon = item.userInfo;
    return icon ? [MGAppIconCatalog imageForAppIcon:icon] : nil;
}

- (void)didSelectItem:(MGIconPickerItem *)item {
    MGAppIconItem *appIcon = item.userInfo;
    NSString *identifier = item.identifier ?: @"";
    if (!appIcon)
        return;

    // The stored choice can be ahead of the system: Instagram reset the icon
    // before the guard existed. Re-picking it then applies it again.
    NSString *liveAlternate = UIApplication.sharedApplication.alternateIconName;
    BOOL liveMatches = appIcon.isPrimary ? liveAlternate.length == 0 : [identifier isEqualToString:liveAlternate];
    if ([identifier isEqualToString:self.selectedIdentifier] && liveMatches) {
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }

    BOOL supportsAlternate = UIApplication.sharedApplication.supportsAlternateIcons;
    MGLog(@"AppIcon", @"[MartyGram] select id='%@' name='%@' primary=%d supportsAlternate=%d currentAlt='%@'",
           identifier, appIcon.displayName, appIcon.isPrimary, supportsAlternate,
           UIApplication.sharedApplication.alternateIconName ?: @"(nil)");

    // Verify the alternate's PNG files actually resolve inside this (re-signed)
    // bundle. A missing loose icon file is the classic cause of the POSIX 35
    // ("resource temporarily unavailable") failure from setAlternateIconName.
    for (NSString *file in appIcon.iconFiles) {
        NSString *resolved = [NSBundle.mainBundle pathForResource:file ofType:@"png"]
                                 ?: [NSBundle.mainBundle pathForResource:file ofType:nil];
        MGLog(@"AppIcon", @"[MartyGram]  iconFile '%@' -> %@", file, resolved ?: @"MISSING");
    }

    if (!supportsAlternate) {
        MGLog(@"AppIcon", @"[MartyGram] abort: supportsAlternateIcons == NO");
        [MGIGAlertPresenter presentAlertFromViewController:self
                                                      title:MGL(@"SETTINGS_APP_ICON_PICKER_APP_ICONS_UNAVAILABLE_TEXT")
                                                    message:MGL(@"SETTINGS_APP_ICON_PICKER_DEVICE_APP_BUILD_NOT_ALLOW_ALTERNATE_APP_ICONS_TEXT")
                                                    actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleDefault handler:nil] ]];
        return;
    }

    NSString *alternateIconName = appIcon.isPrimary ? nil : identifier;
    __weak typeof(self) weakSelf = self;
    [self mg_setAlternateIconName:alternateIconName
                           attempt:1
                       maxAttempts:4
                        completion:^(NSError *error) {
                            __strong typeof(weakSelf) self = weakSelf;
                            if (!self)
                                return;

                            if (error) {
                                [MGIGAlertPresenter presentAlertFromViewController:self
                                                                              title:MGL(@"SETTINGS_APP_ICON_PICKER_CHANGING_APP_ICON_FAILED_TEXT")
                                                                            message:error.localizedDescription ?: MGL(@"SETTINGS_APP_ICON_PICKER_UNABLE_CHANGE_APP_ICON_TEXT")
                                                                            actions:@[ [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_OK") style:MGIGAlertActionStyleDefault handler:nil] ]];
                                return;
                            }

                            self.selectedIdentifier = identifier;
                            [MGAppIconCatalog setStoredSelectedIdentifier:identifier];
                            if (self.onSelect)
                                self.onSelect(identifier);
                            [self refreshSelectionHighlight];
                            MGNotify(@"settings_app_icon", MGL(@"SETTINGS_APP_ICON_PICKER_APP_ICON_CHANGED_TEXT"), appIcon.displayName, @"circle_check_filled", MGNotificationToneForIconResource(@"circle_check_filled"));
                            [self.navigationController popViewControllerAnimated:YES];
                        }];
}

// `setAlternateIconName:` frequently fails on sideloaded/iOS 26 installs with
// NSPOSIXErrorDomain code 35 (EAGAIN) because iconservicesagent transiently
// rejects the request — typically after a re-sideload churns the app's
// LaunchServices registration. The first (failed) call often wakes the daemon,
// so we back off and retry on the main thread; `completion` runs once, on main,
// with the final result.
- (void)mg_setAlternateIconName:(NSString *)name
                         attempt:(NSInteger)attempt
                     maxAttempts:(NSInteger)maxAttempts
                      completion:(void (^)(NSError *error))completion {
    MGLog(@"AppIcon", @"[MartyGram] calling setAlternateIconName:'%@' (attempt %ld/%ld)",
           name ?: @"(nil=primary)", (long)attempt, (long)maxAttempts);
    __weak typeof(self) weakSelf = self;
    [MGAppIconCatalog setSystemAlternateIconName:name
                                       completion:^(NSError *error) {
                                            BOOL isEAGAIN = error && [error.domain isEqualToString:NSPOSIXErrorDomain] && error.code == EAGAIN;
                                            MGLog(@"AppIcon", @"[MartyGram] completion attempt %ld/%ld: domain='%@' code=%ld eagain=%d",
                                                   (long)attempt, (long)maxAttempts, error.domain ?: @"(none)", (long)error.code, isEAGAIN);

                                            if (isEAGAIN && attempt < maxAttempts) {
                                                NSTimeInterval delay = 0.4 * (NSTimeInterval)attempt; // 0.4s, 0.8s, 1.2s
                                                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                                                               dispatch_get_main_queue(), ^{
                                                                   __strong typeof(weakSelf) self = weakSelf;
                                                                   if (!self)
                                                                       return;
                                                                   [self mg_setAlternateIconName:name attempt:attempt + 1 maxAttempts:maxAttempts completion:completion];
                                                               });
                                                return;
                                            }

                                            dispatch_async(dispatch_get_main_queue(), ^{
                                                if (completion)
                                                    completion(error);
                                            });
                                        }];
}

@end
