#import "MGGalleryHiddenSources.h"

#import "../../Utils.h"
#import "../Account/MGAccountManager.h"

NSString *const kMGGalleryHiddenSourcesKey = @"gallery_hidden_sources";
NSNotificationName const MGGalleryHiddenSourcesDidChangeNotification = @"MGGalleryHiddenSourcesDidChangeNotification";

NSArray<NSNumber *> *MGGalleryHiddenSources(void) {
    NSArray *stored = [[NSUserDefaults standardUserDefaults] arrayForKey:kMGGalleryHiddenSourcesKey];
    NSMutableArray<NSNumber *> *sources = [NSMutableArray array];
    for (id value in stored ?: @[]) {
        if ([value isKindOfClass:NSNumber.class])
            [sources addObject:value];
    }
    return [sources copy];
}

NSPredicate *MGGalleryAccountScopePredicate(void) {
    if (![MGUtils getBoolPref:@"gallery_filter_current_account"])
        return nil; // "All accounts"
    NSString *pk = [MGAccountManager currentAccountPK];
    if (pk.length == 0)
        return nil; // logged out / unresolved — don't hide anything
    // Strictly the current account's files. Pre-existing/unassigned files are
    // not shown here; the settings toggle offers to claim them on enable, and
    // any file can be (re)assigned from its edit-details sheet.
    return [NSPredicate predicateWithFormat:@"ownerAccountPK == %@", pk];
}

NSPredicate *MGGalleryVisibleSourcesPredicate(void) {
    NSMutableArray<NSPredicate *> *parts = [NSMutableArray array];

    NSArray<NSNumber *> *hidden = MGGalleryHiddenSources();
    if (hidden.count > 0)
        [parts addObject:[NSPredicate predicateWithFormat:@"NOT (source IN %@)", hidden]];

    NSPredicate *accountScope = MGGalleryAccountScopePredicate();
    if (accountScope)
        [parts addObject:accountScope];

    if (parts.count == 0)
        return nil;
    if (parts.count == 1)
        return parts.firstObject;
    return [NSCompoundPredicate andPredicateWithSubpredicates:parts];
}

BOOL MGGallerySourceIsHidden(NSInteger source) {
    return [MGGalleryHiddenSources() containsObject:@(source)];
}

void MGGallerySetSourceHidden(NSInteger source, BOOL hidden) {
    NSMutableSet<NSNumber *> *sources = [NSMutableSet setWithArray:MGGalleryHiddenSources()];
    if (hidden)
        [sources addObject:@(source)];
    else
        [sources removeObject:@(source)];
    NSArray *sorted = [sources.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [[NSUserDefaults standardUserDefaults] setObject:sorted forKey:kMGGalleryHiddenSourcesKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:MGGalleryHiddenSourcesDidChangeNotification object:nil];
}
