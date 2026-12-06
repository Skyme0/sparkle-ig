#import "MGStrings.h"
#import "MGInstantsSavedUsersViewController.h"

#import "../../Utils.h"
#import "../ActionButton/ActionButtonLookupUtils.h"
#import "../Gallery/MGGalleryCoreDataStack.h"
#import "../Gallery/MGGalleryFile.h"
#import "../Gallery/MGGalleryLockViewController.h"
#import "../Gallery/MGGalleryManager.h"
#import "../Gallery/MGGalleryViewController.h"
#import "../Messages/MGDirectUserResolver.h"
#import "../UI/MGChrome.h"
#import "../UI/MGMediaChrome.h"

/// One author's saved Instants, as counted straight out of the Gallery.
@interface MGInstantsSavedUser : NSObject
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy, nullable) NSString *pk;
@property (nonatomic, assign) NSUInteger count;
@property (nonatomic, strong, nullable) NSDate *lastSaved;
@end

@implementation MGInstantsSavedUser
@end

/// Fetches every Instant in the Gallery, folded into one entry per author.
///
/// A dictionary fetch rather than object faults: this only needs four scalar columns, and
/// the list is rebuilt every time the sheet opens.
static NSArray<MGInstantsSavedUser *> *MGInstantsSavedUsers(void) {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    if (!ctx)
        return @[];

    NSFetchRequest *request = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    request.resultType = NSDictionaryResultType;
    request.propertiesToFetch = @[ @"sourceUsername", @"sourceUserPK", @"dateAdded" ];
    request.predicate = [NSPredicate predicateWithFormat:@"source == %@ AND sourceUsername != nil AND sourceUsername != %@",
                                                         @(MGGallerySourceInstants), @""];

    NSArray<NSDictionary *> *rows = [ctx executeFetchRequest:request error:nil];
    if (rows.count == 0)
        return @[];

    // Usernames are matched case-insensitively everywhere else in the Gallery (the filter
    // predicate uses ==[c]), so fold on a lowercase key and keep the first spelling seen.
    NSMutableDictionary<NSString *, MGInstantsSavedUser *> *byKey = [NSMutableDictionary dictionary];
    for (NSDictionary *row in rows) {
        NSString *username = [MGStringFromValue(row[@"sourceUsername"])
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (username.length == 0)
            continue;

        NSString *key = username.lowercaseString;
        MGInstantsSavedUser *entry = byKey[key];
        if (!entry) {
            entry = [MGInstantsSavedUser new];
            entry.username = username;
            byKey[key] = entry;
        }
        entry.count++;
        if (entry.pk.length == 0)
            entry.pk = MGStringFromValue(row[@"sourceUserPK"]);

        NSDate *dateAdded = [row[@"dateAdded"] isKindOfClass:NSDate.class] ? row[@"dateAdded"] : nil;
        if (dateAdded && (!entry.lastSaved || [dateAdded compare:entry.lastSaved] == NSOrderedDescending))
            entry.lastSaved = dateAdded;
    }

    // Most recently saved first: the person whose Instant you just kept is the one you are
    // most likely looking for.
    return [byKey.allValues sortedArrayUsingComparator:^NSComparisonResult(MGInstantsSavedUser *a, MGInstantsSavedUser *b) {
        if (a.lastSaved && b.lastSaved && ![a.lastSaved isEqualToDate:b.lastSaved])
            return [b.lastSaved compare:a.lastSaved];
        if (a.lastSaved && !b.lastSaved)
            return NSOrderedAscending;
        if (!a.lastSaved && b.lastSaved)
            return NSOrderedDescending;
        return [a.username localizedCaseInsensitiveCompare:b.username];
    }];
}

@implementation MGInstantsSavedUsersViewController

+ (BOOL)hasSavedInstants {
    NSManagedObjectContext *ctx = [MGGalleryCoreDataStack shared].viewContext;
    if (!ctx)
        return NO;
    NSFetchRequest *request = [[NSFetchRequest alloc] initWithEntityName:@"MGGalleryFile"];
    request.predicate = [NSPredicate predicateWithFormat:@"source == %@ AND sourceUsername != nil AND sourceUsername != %@",
                                                         @(MGGallerySourceInstants), @""];
    request.fetchLimit = 1;
    return [ctx countForFetchRequest:request error:nil] > 0;
}

+ (void)presentFromViewController:(UIViewController *)presenter {
    if (!presenter)
        presenter = topMostController();
    while (presenter.presentedViewController)
        presenter = presenter.presentedViewController;
    if (!presenter)
        return;

    __weak UIViewController *weakPresenter = presenter;
    void (^present)(void) = ^{
        // The unlock screen may have come and gone in between, so fall back to whatever is
        // on top if the original presenter left the hierarchy.
        UIViewController *target = weakPresenter.view.window ? weakPresenter : topMostController();
        while (target.presentedViewController)
            target = target.presentedViewController;
        if (!target)
            return;
        MGInstantsSavedUsersViewController *vc = [[MGInstantsSavedUsersViewController alloc] init];
        UINavigationController *nav = [[MGChromeNavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        [target presentViewController:nav animated:YES completion:nil];
    };

    // The list names everyone whose Instants you kept, so it is behind the same lock as
    // the Gallery it reads from -- and authenticating here means no flash of the list.
    MGGalleryManager *manager = [MGGalleryManager sharedManager];
    if (manager.isLockEnabled && !manager.isUnlocked) {
        [MGGalleryLockViewController presentUnlockFromViewController:presenter
                                                          completion:^(BOOL success) {
                                                              if (success)
                                                                  present();
                                                          }];
    } else {
        present();
    }
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = MGL(@"INSTANTS_INSTANTS_SAVED_USERS_SAVED_INSTANTS_TEXT");
        self.allowsDelete = NO;
        self.emptyTitle = MGL(@"INSTANTS_INSTANTS_SAVED_USERS_NO_SAVED_INSTANTS_TEXT");
        self.emptySubtitle = MGL(@"INSTANTS_INSTANTS_SAVED_USERS_INSTANTS_SAVE_AUTO_SAVE_SHOW_UP_HERE_GROUPED_WHO_TEXT");
        self.emptySearchSubtitle = MGL(@"PROFILE_PROFILE_ANALYZER_LIST_NO_ACCOUNTS_MATCH_SEARCH_TEXT");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    MGMediaChromeSetLeadingTopBarItems(self.navigationItem,
                                        @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(mg_closeTapped)) ]);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Counts change while the sheet is open (the user browsed a folder and deleted, or an
    // auto-save landed), so rebuild rather than trusting the load-time snapshot.
    [self reloadItems];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Re-lock on the way out, the way the Gallery does when it is dismissed: the gallery
    // pushed from here is not the root of this stack, so its own re-lock never runs.
    if ((self.isBeingDismissed || self.navigationController.isBeingDismissed) &&
        [MGGalleryManager sharedManager].isLockEnabled) {
        [[MGGalleryManager sharedManager] lockGallery];
    }
}

- (void)mg_closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSArray<MGUserListItem *> *)buildItems {
    NSMutableArray<MGUserListItem *> *items = [NSMutableArray array];
    for (MGInstantsSavedUser *user in MGInstantsSavedUsers()) {
        MGUserListItem *item = [MGUserListItem new];
        item.pk = user.pk;
        item.title = [@"@" stringByAppendingString:user.username];
        item.subtitle = user.count == 1 ? MGL(@"INSTANTS_INSTANTS_SAVED_USERS_INSTANT_TEXT")
                                        : [NSString stringWithFormat:MGL(@"INSTANTS_INSTANTS_SAVED_USERS_VALUE_INSTANTS_FORMAT"), (unsigned long)user.count];
        if (user.pk.length > 0)
            item.avatarURLString = mgDirectUserResolverProfilePicURLStringForPK(user.pk);
        item.representedObject = user;
        [items addObject:item];
    }
    return items;
}

- (void)didSelectItem:(MGUserListItem *)item {
    MGInstantsSavedUser *user = [item.representedObject isKindOfClass:MGInstantsSavedUser.class] ? item.representedObject : nil;
    if (user.username.length == 0)
        return;
    // Pushed into this sheet's navigation stack rather than presented on top of it: a
    // second sheet sliding up over the first reads as a detour, a push reads as going one
    // level deeper. The gallery renders a back chevron for us when it isn't the root.
    MGGalleryViewController *gallery =
        [MGGalleryViewController galleryFilteredToSources:[NSSet setWithObject:@(MGGallerySourceInstants)]
                                                usernames:[NSSet setWithObject:user.username]
                                                    title:item.title];
    [self.navigationController pushViewController:gallery animated:YES];
}

@end
