#import "MGDestinations.h"
#import "MGStrings.h"

#import "../../Features/Messages/DeletedMessagesLog/MGDeletedMessagesViewController.h"
#import "../../Features/Profile/ProfileAnalyzer/MGProfileAnalyzerViewController.h"
#import "../../Utils.h"
#import "../Downloads/MGDownloadService.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../Instants/MGInstantsSavedUsersViewController.h"

NSString *const MGDestinationSettings = @"settings";
NSString *const MGDestinationGallery = @"gallery";
NSString *const MGDestinationAnalyzer = @"analyzer";
NSString *const MGDestinationDeletedMessages = @"deleted";
NSString *const MGDestinationDownloads = @"downloads";
NSString *const MGDestinationSavedInstants = @"saved_instants";
NSString *const MGDestinationInstagramSaved = @"ig_saved";
NSString *const MGDestinationClipboardLink = @"clipboard_link";
NSString *const MGDestinationClipboardLinkOrUsername = @"clipboard_username";

// Implemented next to the hooks that own them: Saved goes through the same
// Instagram route the Saved tab uses, and the clipboard holds through the
// Search tab hold's resolver.
#ifdef __cplusplus
extern "C" {
#endif
BOOL MGOpenInstagramSavedHome(void);
void MGOpenInstagramLinkFromClipboard(BOOL includeUsername);
#ifdef __cplusplus
}
#endif

@interface MGDestination ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, copy, nullable) NSString *compactTitle;
@property (nonatomic, copy, readwrite) NSString *iconName;
@property (nonatomic, readwrite) MGDestinationGroup group;
@property (nonatomic, readwrite) MGDestinationPlacement placements;
@property (nonatomic, copy) void (^opener)(UIWindow *_Nullable window);
@property (nonatomic, copy, nullable) UIViewController *_Nullable (^tabRootBuilder)(void);
@end

@implementation MGDestination

+ (instancetype)destinationWithIdentifier:(NSString *)identifier
                                    title:(NSString *)title
                                 iconName:(NSString *)iconName
                                    group:(MGDestinationGroup)group
                               placements:(MGDestinationPlacement)placements
                                   opener:(void (^)(UIWindow *_Nullable))opener {
    MGDestination *destination = [MGDestination new];
    destination.identifier = identifier;
    destination.title = title;
    destination.iconName = iconName;
    destination.group = group;
    destination.placements = placements;
    destination.opener = opener;
    return destination;
}

- (NSString *)shortTitle {
    return self.compactTitle ?: self.title;
}

- (void)openFromWindow:(UIWindow *)window {
    MGLog(@"Destinations", @"[MartyGram] Opening destination %@", self.identifier);
    if (self.opener)
        self.opener(window);
}

- (UIViewController *)makeTabRootViewController {
    return self.tabRootBuilder ? self.tabRootBuilder() : nil;
}

@end

NSArray<MGDestination *> *MGAllDestinations(void) {
    static NSArray<MGDestination *> *destinations;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGDestinationPlacement everywhere = MGDestinationPlacementHold | MGDestinationPlacementHeaderButton;
        destinations = @[
            [MGDestination destinationWithIdentifier:MGDestinationGallery
                                                title:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                             iconName:@"martygram_gallery"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   [MGGalleryViewController presentGallery];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationAnalyzer
                                                title:MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE")
                                             iconName:@"profile_analyzer"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   [MGProfileAnalyzerViewController presentFromTop];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationDeletedMessages
                                                title:MGL(@"ALERT_ACTION_DELETED_MESSAGES")
                                             iconName:@"channels"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   [MGDeletedMessagesViewController presentFromViewController:nil];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationDownloads
                                                title:MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE")
                                             iconName:@"download"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   [MGDownloadService presentDownloadsHistorySheet];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationSavedInstants
                                                title:MGL(@"INSTANTS_INSTANTS_SAVED_USERS_SAVED_INSTANTS_TEXT")
                                             iconName:@"instants"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   [MGInstantsSavedUsersViewController presentFromViewController:nil];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationSettings
                                                title:MGL(@"FEED_DESTINATIONS_MARTYGRAM_SETTINGS_TITLE")
                                             iconName:@"settings"
                                                group:MGDestinationGroupMartyGram
                                           placements:everywhere
                                               opener:^(UIWindow *window) {
                                                   UIWindow *host = window ?: UIApplication.sharedApplication.keyWindow;
                                                   if (host)
                                                       [MGUtils showSettingsVC:host];
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationInstagramSaved
                                                title:MGL(@"TAB_SAVED")
                                             iconName:@"save"
                                                group:MGDestinationGroupInstagram
                                           placements:everywhere
                                               opener:^(__unused UIWindow *window) {
                                                   if (!MGOpenInstagramSavedHome())
                                                       MGLog(@"Destinations", @"[MartyGram] Saved could not be opened from here");
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationClipboardLink
                                                title:MGL(@"INTERFACE_EXPLORE_SEARCH_OPEN_CLIPBOARD_LINK_TITLE")
                                             iconName:@"link"
                                                group:MGDestinationGroupAction
                                           placements:MGDestinationPlacementHold
                                               opener:^(__unused UIWindow *window) {
                                                   MGOpenInstagramLinkFromClipboard(NO);
                                               }],
            [MGDestination destinationWithIdentifier:MGDestinationClipboardLinkOrUsername
                                                title:MGL(@"INTERFACE_TAB_BAR_HOLD_CLIPBOARD_LINK_OR_USERNAME")
                                             iconName:@"mention"
                                                group:MGDestinationGroupAction
                                           placements:MGDestinationPlacementHold
                                               opener:^(__unused UIWindow *window) {
                                                   MGOpenInstagramLinkFromClipboard(YES);
                                               }],
        ];
        for (MGDestination *destination in destinations) {
            if ([destination.identifier isEqualToString:MGDestinationClipboardLink])
                destination.compactTitle = MGL(@"INTERFACE_TAB_BAR_HOLD_CLIPBOARD_LINK_SHORT");
            else if ([destination.identifier isEqualToString:MGDestinationClipboardLinkOrUsername])
                destination.compactTitle = MGL(@"INTERFACE_TAB_BAR_HOLD_CLIPBOARD_LINK_OR_USERNAME_SHORT");
        }
    });
    return destinations;
}

NSArray<MGDestination *> *MGDestinationsForPlacement(MGDestinationPlacement placement) {
    NSMutableArray<MGDestination *> *matches = [NSMutableArray array];
    for (MGDestination *destination in MGAllDestinations()) {
        if (destination.placements & placement)
            [matches addObject:destination];
    }
    return matches;
}

MGDestination *MGDestinationForIdentifier(NSString *identifier) {
    if (identifier.length == 0)
        return nil;
    for (MGDestination *destination in MGAllDestinations()) {
        if ([destination.identifier isEqualToString:identifier])
            return destination;
    }
    return nil;
}
