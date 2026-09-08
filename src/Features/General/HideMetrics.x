#import "../../Utils.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "../../App/MGPerfMeter.h"

// IG 436+ : the reels vertical UFI no longer drives the visible counts through
// its setNumLikes:/setNumComments:/... setters. Counts are rendered by per-type
// lazy count buttons (IGSundialLikeCountButton / IGSundialUFIButtonWithCount)
// that the UFI configures from an immutable IGSundialViewerUFIViewModel. We can't
// mutate that value object, so instead we reach the type-specific buttons after
// the UFI configures/lays out and suppress just their count display.

// Hides a lazily-created count button (stored as an IGLazyView ivar). The like
// and repost counts live in dedicated count buttons, so hiding the whole lazy
// view removes only the number, not the action button.
static void MGHideLazyCountView(id owner, const char *ivarName) {
    id lazy = [MGUtils getIvarForObj:owner name:ivarName];
    if (!lazy)
        return;
    if ([lazy respondsToSelector:@selector(hide)]) {
        ((void (*)(id, SEL))objc_msgSend)(lazy, @selector(hide));
    }
}

// Clears the count label on an IGSundialUFIButtonWithCount-style button (save /
// comment / reshare counts share the icon button, so we blank just the label).
static void MGHideButtonCountLabel(id button) {
    if (!button || ![button respondsToSelector:@selector(label)])
        return;
    id label = ((id (*)(id, SEL))objc_msgSend)(button, @selector(label));
    if ([label isKindOfClass:[UILabel class]]) {
        ((UILabel *)label).text = @"";
        ((UILabel *)label).hidden = YES;
    }
}

static id MGControlForSelector(id ufi, SEL sel) {
    if (![ufi respondsToSelector:sel])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(ufi, sel);
}

static void MGApplyReelsMetricHiding(id ufi) {
    if (!ufi)
        return;

    if ([MGUtils getBoolPref:@"reels_hide_like_count"]) {
        MGHideLazyCountView(ufi, "lazyLikeCountButton");
        MGHideLazyCountView(ufi, "lazyLikesLabelButton");
    }
    if ([MGUtils getBoolPref:@"reels_hide_repost_count"]) {
        MGHideLazyCountView(ufi, "lazyRepostCountButton");
        MGHideButtonCountLabel(MGControlForSelector(ufi, @selector(repostButton)));
    }
    if ([MGUtils getBoolPref:@"reels_hide_save_count"]) {
        MGHideButtonCountLabel([MGUtils getIvarForObj:ufi name:"saveButton"]);
    }
    if ([MGUtils getBoolPref:@"reels_hide_comment_count"]) {
        MGHideButtonCountLabel(MGControlForSelector(ufi, @selector(commentButton)));
    }
    if ([MGUtils getBoolPref:@"reels_hide_reshare_count"]) {
        MGHideButtonCountLabel(MGControlForSelector(ufi, @selector(sendButton)));
    }
}

%group MGHideMetricsHooks

%hook IGSundialViewerVerticalUFI
- (void)configureWithViewModel:(id)model {
    %orig;
    MGApplyReelsMetricHiding(self);
}
- (void)configureWithMedia:(id)media interactionCountVisibilityHelper:(id)helper {
    %orig;
    MGApplyReelsMetricHiding(self);
}
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"HideMetrics.layoutSubviews");
    MGApplyReelsMetricHiding(self);
}
%end

%hook IGUFIButtonWithCountsView
- (void)setCountString:(id)string showButton:(BOOL)showButton {
    if ([self.superview isKindOfClass:%c(IGUFIInteractionCountsView)]) {
        IGUFIInteractionCountsView *countsView = (IGUFIInteractionCountsView *)self.superview;
        UIView *likesView = [countsView valueForKey:@"_likesView"];
        UIView *commentsView = [countsView valueForKey:@"_commentsView"];
        UIView *repostView = [countsView valueForKey:@"_repostView"];
        UIView *sendView = [countsView valueForKey:@"_sendView"];

        if (self == likesView && [MGUtils getBoolPref:@"feed_hide_like_count"]) {
            return %orig(@"", showButton);
        } else if (self == commentsView && [MGUtils getBoolPref:@"feed_hide_comment_count"]) {
            return %orig(@"", showButton);
        } else if (self == repostView && [MGUtils getBoolPref:@"feed_hide_repost_count"]) {
            return %orig(@"", showButton);
        } else if (self == sendView && [MGUtils getBoolPref:@"feed_hide_reshare_count"]) {
            return %orig(@"", showButton);
        }
    }
    return %orig(string, showButton);
}
%end

%end

void MGInstallHideMetricsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_hide_like_count"] &&
        ![MGUtils getBoolPref:@"feed_hide_comment_count"] &&
        ![MGUtils getBoolPref:@"feed_hide_repost_count"] &&
        ![MGUtils getBoolPref:@"feed_hide_reshare_count"] &&
        ![MGUtils getBoolPref:@"reels_hide_like_count"] &&
        ![MGUtils getBoolPref:@"reels_hide_reshare_count"] &&
        ![MGUtils getBoolPref:@"reels_hide_comment_count"] &&
        ![MGUtils getBoolPref:@"reels_hide_repost_count"] &&
        ![MGUtils getBoolPref:@"reels_hide_save_count"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGHideMetricsHooks, IGSundialViewerVerticalUFI = MGReelsVerticalUFIClass());
    });
}
