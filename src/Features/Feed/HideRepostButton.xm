#import "../../InstagramHeaders.h"
#import "../../Utils.h"

static inline BOOL MGHideFeedRepostEnabled(void) {
    return [MGUtils getBoolPref:@"feed_hide_repost_btn"];
}

static inline BOOL MGHideReelsRepostEnabled(void) {
    return [MGUtils getBoolPref:@"reels_hide_repost_btn"];
}

static void MGHideFeedRepostButtons(id view) {
    if (!MGHideFeedRepostEnabled())
        return;

    for (NSString *ivarName in @[ @"_repostView", @"_undoRepostButton" ]) {
        id candidate = [MGUtils getIvarForObj:view name:ivarName.UTF8String];
        if ([candidate isKindOfClass:[UIView class]]) {
            ((UIView *)candidate).hidden = YES;
        }
    }

    for (NSString *ivarName in @[ @"_lazyRepostButtonContainer", @"_lazyUndoRepostButtonContainer" ]) {
        id container = [MGUtils getIvarForObj:view name:ivarName.UTF8String];
        if (container) {
            if ([container respondsToSelector:@selector(setIsHidden:)]) {
                [container setIsHidden:YES];
            }
            if ([container respondsToSelector:@selector(viewIfLoaded)]) {
                UIView *innerView = [container viewIfLoaded];
                if (innerView) {
                    innerView.hidden = YES;
                }
            }
        }
    }
}

%group MGHideRepostButtonHooks

%hook IGUFIButtonBarView
- (void)updateUFIWithButtonsConfig:(id)config interactionCountProvider:(id)provider {
    %orig(config, provider);
    MGHideFeedRepostButtons(self);
}
%end

%hook IGUFIInteractionCountsView
- (void)updateUFIWithButtonsConfig:(id)config interactionCountProvider:(id)provider {
    %orig(config, provider);
    MGHideFeedRepostButtons(self);
}
%end

%hook IGSundialViewerUFIViewModel
- (BOOL)shouldShowRepostButton {
    if (MGHideReelsRepostEnabled()) {
        return NO;
    }

    return %orig;
}
%end

%end

extern "C" void MGInstallHideRepostButtonHooksIfEnabled(void) {
    if (!MGHideFeedRepostEnabled() && !MGHideReelsRepostEnabled())
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideRepostButtonHooks);
    });
}
