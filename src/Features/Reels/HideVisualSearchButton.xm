#import "../../InstagramHeaders.h"
#import "../../Utils.h"

static inline BOOL MGHideReelsVisualSearchEnabled(void) {
    return [MGUtils getBoolPref:@"reels_hide_visual_search_btn"];
}

// The reels column decides visibility inside its own Swift layout, so the view
// model answer alone does not keep the button out. Hiding the lazy view before
// layout runs lets the column close the gap by itself.
static void MGHideReelsVisualSearchButton(UIView *ufi) {
    if (!MGHideReelsVisualSearchEnabled())
        return;

    for (NSString *ivarName in @[ @"lazyVisualSearchButton", @"_lazyVisualSearchButton" ]) {
        id lazyView = [MGUtils getIvarForObj:ufi name:ivarName.UTF8String];
        if (![lazyView respondsToSelector:@selector(hide)])
            continue;

        [lazyView hide];
        return;
    }
}

%group MGHideVisualSearchReelsColumnHooks

%hook IGSundialViewerVerticalUFI
- (void)configureWithViewModel:(id)model {
    %orig;
    MGHideReelsVisualSearchButton(self);
}
- (void)configureWithMedia:(id)media interactionCountVisibilityHelper:(id)helper {
    %orig;
    MGHideReelsVisualSearchButton(self);
}
- (void)layoutSubviews {
    MGHideReelsVisualSearchButton(self);
    %orig;
}
%end

%end

%group MGHideVisualSearchButtonHooks

%hook IGSundialViewerUFIViewModel
- (BOOL)shouldShowVisualSearchButton {
    if (MGHideReelsVisualSearchEnabled()) {
        return NO;
    }

    return %orig;
}
%end

%end

extern "C" void MGInstallHideVisualSearchButtonHooksIfEnabled(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideVisualSearchButtonHooks);

        Class ufiClass = MGReelsVerticalUFIClass();
        if (ufiClass) {
            %init(MGHideVisualSearchReelsColumnHooks, IGSundialViewerVerticalUFI = ufiClass);
        }
    });
}
