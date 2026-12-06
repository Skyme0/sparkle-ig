#import "MGStrings.h"
#import "../../AssetUtils.h"
#import "../../Shared/Stories/MGStoryViewersSearchViewController.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Utils.h"
#import <objc/runtime.h>
#import "../../App/MGPerfMeter.h"

// MartyGram-native "Search Viewer List". Instagram Plus's own viewer search is
// server-enforced (the GraphQL search rejects non-subscribers), so instead of
// unlocking it we add our own search entry point to your story's viewer list.
// Tapping it fetches the full viewer list via the private list_reel_media_viewer
// endpoint (see MGStoryViewersFetcher) and opens a searchable/filterable sheet.
//
// The entry point is a magnifying-glass button pinned to the trailing edge of
// the "Who viewed this story" section header (an IGLabelSupplementaryView),
// vertically in line with the trash / reply buttons on the right. Living inside
// that header keeps it native and scrolls it with the list instead of floating
// over the viewer rows. We scope the injection to headers whose enclosing VC is
// an IGStoryViewersListViewController and keep a single button per VC.

static char kMGSearchButtonKey;

@interface IGStoryViewersListViewController (MGSearchViewerList)
- (void)mg_openViewerSearch;
@end

@interface IGLabelSupplementaryView (MGSearchViewerList)
- (void)mg_maybeAddViewerSearchButton;
@end

static inline BOOL MGSearchViewerListEnabled(void) {
    return [MGUtils getBoolPref:@"stories_search_viewer_list"];
}

// Walks the responder chain from a view up to its enclosing viewers-list VC.
static UIViewController *MGViewersListVCForView(UIView *view) {
    UIResponder *responder = view;
    NSInteger hops = 0;
    while (responder && hops++ < 30) {
        if ([responder isKindOfClass:%c(IGStoryViewersListViewController)])
            return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

// Resolves the numeric media pk (no `_userid` suffix) from a story item object.
static NSString *MGViewerMediaIDFromItem(id item) {
    if (!item)
        return nil;
    NSArray *hosts = @[ item ];
    @try {
        for (NSString *nested in @[ @"media", @"storyItem", @"item" ]) {
            if ([item respondsToSelector:NSSelectorFromString(nested)]) {
                id sub = [item valueForKey:nested];
                if (sub)
                    hosts = [hosts arrayByAddingObject:sub];
            }
        }
    } @catch (__unused NSException *e) {
    }
    for (id host in hosts) {
        for (NSString *sel in @[ @"pk", @"mediaID", @"mediaId", @"id", @"mediaIdentifier" ]) {
            @try {
                if (![host respondsToSelector:NSSelectorFromString(sel)])
                    continue;
                id value = [host valueForKey:sel];
                NSString *str = nil;
                if ([value isKindOfClass:[NSString class]])
                    str = value;
                else if ([value respondsToSelector:@selector(stringValue)])
                    str = [value stringValue];
                if (str.length > 0)
                    return [str componentsSeparatedByString:@"_"].firstObject ?: str;
            } @catch (__unused NSException *e) {
            }
        }
    }
    return nil;
}

// Returns YES when any visible control other than `ignored` lives under `view`.
static BOOL MGViewHasVisibleControl(UIView *view, UIView *ignored, NSInteger depth) {
    for (UIView *sub in view.subviews) {
        if (sub == ignored || sub.hidden || sub.alpha < 0.01)
            continue;
        if ([sub isKindOfClass:[UIControl class]] && sub.userInteractionEnabled)
            return YES;
        if (depth < 4 && MGViewHasVisibleControl(sub, ignored, depth + 1))
            return YES;
    }
    return NO;
}

// The viewers list can show several label headers (comments, replies, viewers).
// Only the viewer header is a bare title; the others carry a trailing accessory
// such as "See all". Detect that structurally so the check does not depend on
// localized header text.
static BOOL MGHeaderCanHostSearchButton(UIView *header, UIView *button) {
    @try {
        UIView *rightView = [header valueForKey:@"_rightView"];
        if ([rightView isKindOfClass:[UIView class]] && rightView != button && !rightView.hidden && rightView.alpha > 0.01 &&
            rightView.superview)
            return NO;
    } @catch (__unused NSException *e) {
    }
    return !MGViewHasVisibleControl(header, button, 0);
}

%group MGSearchViewerListHooks

%hook IGLabelSupplementaryView

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"SearchStoryViewers.layoutSubviews");
    if (!MGSearchViewerListEnabled())
        return;
    [self mg_maybeAddViewerSearchButton];
}

%new
- (void)mg_maybeAddViewerSearchButton {
    UIViewController *vc = MGViewersListVCForView(self);
    if (!vc)
        return; // not a story viewer list header

    MGChromeButton *button = objc_getAssociatedObject(vc, &kMGSearchButtonKey);
    if (!MGHeaderCanHostSearchButton(self, button)) {
        // A header with its own trailing control (the comments section's
        // "See all") would sit under the glyph. Evict the button if a reused
        // header turned into one of those.
        if (button.superview == self) {
            [button removeFromSuperview];
            MGLog(@"ViewerSearch", @"[MartyGram] Moved search button off a header with its own accessory");
        }
        return;
    }
    if (button.superview && button.superview != self && button.window)
        return; // already placed on another eligible header

    if (!button) {
        // MGChromeButton keeps the glyph inside a secure canvas so it stays
        // visible/tappable normally but is redacted from screenshots/recordings
        // when "Hide UI on Capture" is on (same primitive as the seen buttons).
        button = [[MGChromeButton alloc] initWithSymbol:@"" pointSize:24.0 diameter:44.0];
        button.bubbleColor = UIColor.clearColor;
        button.iconTint = [MGUtils MGColor_InstagramPrimaryText];
        UIImage *icon = [MGAssetUtils instagramIconNamed:@"search" pointSize:24.0 renderingMode:UIImageRenderingModeAlwaysTemplate]
                            ?: [UIImage systemImageNamed:@"magnifyingglass"];
        button.iconView.image = [icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        // Box sits flush to the trailing edge; nudge the glyph in so it lines up
        // with the trash / reply column instead of hugging the screen edge.
        button.iconOffset = UIOffsetMake(-6.0, 0.0);
        button.accessibilityLabel = MGL(@"STORIES_SEARCH_STORY_VIEWERS_SEARCH_VIEWERS_TEXT");
        [button addTarget:vc action:@selector(mg_openViewerSearch) forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(vc, &kMGSearchButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // The header lays out with frames and we run inside its layoutSubviews, so
    // constraints added here would not resolve until some later layout pass (the
    // glyph sat at the top-left until a screenshot or tap forced one). Position
    // the button by frame on every pass instead: flush to the trailing edge and
    // vertically centered with the right-hand button column.
    if (button.superview != self) {
        [self addSubview:button];
        MGLog(@"ViewerSearch", @"[MartyGram] Pinned search button to viewers header");
    }
    button.translatesAutoresizingMaskIntoConstraints = YES;
    CGRect bounds = self.bounds;
    button.frame = CGRectMake(CGRectGetMaxX(bounds) - 44.0, CGRectGetMidY(bounds) - 22.0, 44.0, 44.0);
    [self bringSubviewToFront:button];
}

%end

%hook IGStoryViewersListViewController

%new
- (void)mg_openViewerSearch {
    id item = nil;
    @try {
        item = [self valueForKey:@"item"]; // maps to the _item ivar
    } @catch (__unused NSException *e) {
    }
    NSString *mediaID = MGViewerMediaIDFromItem(item);
    if (mediaID.length == 0) {
        MGLog(@"ViewerSearch", @"[MartyGram] Could not resolve media id from viewer list item");
        return;
    }
    [MGStoryViewersSearchViewController presentForMediaID:mediaID title:MGL(@"STORIES_SEARCH_STORY_VIEWERS_STORY_VIEWERS_TEXT")];
}

%end

%end

void MGInstallSearchStoryViewersHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGSearchViewerListHooks);
    });
}
