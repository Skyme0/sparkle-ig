#import "HideReelsHeader.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

NSNotificationName const MGHideReelsHeaderDidChangeNotification = @"MGHideReelsHeaderDidChangeNotification";

// Marks a bar MartyGram hid, so turning the preference off only ever restores bars we took down and
// never overrides Instagram hiding its own chrome.
static char kMGReelsHeaderHiddenKey;

// Bars stay alive for the whole session, so a live preference change has to reach the ones already
// on screen. Weak membership keeps a dismissed viewer's bar from being held here.
static NSHashTable<UIView *> *MGLiveReelsHeaders(void) {
    static NSHashTable *headers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        headers = [NSHashTable weakObjectsHashTable];
    });
    return headers;
}

// Hiding is reversible: removing the bar from its superview drops the constraints that position it
// and there is no faithful way to put it back, so visibility is what gets toggled.
static void MGApplyReelsHeaderVisibility(UIView *bar) {
    BOOL hide = [MGUtils getBoolPref:@"reels_hide_header"];
    BOOL hiddenByMartyGram = [objc_getAssociatedObject(bar, &kMGReelsHeaderHiddenKey) boolValue];

    if (hide && !hiddenByMartyGram) {
        MGLog(@"General", @"[MartyGram] Hiding reels header %@", NSStringFromClass([bar class]));
        bar.hidden = YES;
        objc_setAssociatedObject(bar, &kMGReelsHeaderHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!hide && hiddenByMartyGram) {
        MGLog(@"General", @"[MartyGram] Restoring reels header %@", NSStringFromClass([bar class]));
        bar.hidden = NO;
        objc_setAssociatedObject(bar, &kMGReelsHeaderHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}

static void MGTrackReelsHeader(UIView *bar) {
    MG_PERF_SCOPE(@"HideReelsHeader.didMoveToWindow");

    [MGLiveReelsHeaders() addObject:bar];
    MGApplyReelsHeaderVisibility(bar);
}

// Two navigation bar implementations ship side by side and which one the reels viewer builds is
// decided server side, so both are hooked. The Swift bar is the one in use on current builds; the
// older bar is kept for IG 410, which is the last version supported on iOS 15.
%group MGHideReelsHeaderHooks

// Demangled: IGSundialViewerNavigationBarSwift.IGSundialViewerNavigationBar
%hook _TtC33IGSundialViewerNavigationBarSwift28IGSundialViewerNavigationBar
- (void)didMoveToWindow {
    %orig;
    MGTrackReelsHeader(self);
}

// Instagram restoring its own chrome would otherwise undo the hide for the rest of the session.
- (void)setHidden:(BOOL)hidden {
    if (!hidden && [MGUtils getBoolPref:@"reels_hide_header"]) {
        return %orig(YES);
    }
    %orig;
}
%end

%hook IGSundialViewerNavigationBarOld
- (void)didMoveToWindow {
    %orig;
    MGTrackReelsHeader(self);
}

- (void)setHidden:(BOOL)hidden {
    if (!hidden && [MGUtils getBoolPref:@"reels_hide_header"]) {
        return %orig(YES);
    }
    %orig;
}
%end

%end

void MGInstallHideReelsHeaderHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"reels_hide_header"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideReelsHeaderHooks);

        // Reconcile bars already built when the preference is turned off from settings.
        [[NSNotificationCenter defaultCenter] addObserverForName:MGHideReelsHeaderDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            for (UIView *bar in [MGLiveReelsHeaders() allObjects]) {
                MGApplyReelsHeaderVisibility(bar);
            }
        }];
    });
}
