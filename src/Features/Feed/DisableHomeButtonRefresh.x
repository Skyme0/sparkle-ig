#import "../../Utils.h"

static NSInteger const kMGFeedRefreshReasonHomeButton = 5;

static BOOL mgShouldBlockFeedRefresh(void) {
    return [MGUtils getBoolPref:@"feed_disable_home_refresh"];
}

static BOOL mgScrollViewToTopWithoutRefresh(UIScrollView *scrollView) {
    if (![scrollView isKindOfClass:[UIScrollView class]]) {
        return NO;
    }

    CGPoint topOffset = CGPointMake(scrollView.contentOffset.x, -scrollView.adjustedContentInset.top);
    if (CGPointEqualToPoint(scrollView.contentOffset, topOffset)) {
        return NO;
    }

    [scrollView setContentOffset:topOffset animated:YES];
    return NO;
}

%group MGDisableHomeButtonRefreshHooks

%hook IGMainFeedViewController
- (void)refreshFeedWithFetchReason:(NSInteger)reason animated:(BOOL)animated {
    if (mgShouldBlockFeedRefresh() && reason == kMGFeedRefreshReasonHomeButton) {
        MGLog(@"General", @"[MartyGram] Blocking home-button feed refresh");
        return;
    }

    %orig;
}
%end

%hook IGMainFeedScrollViewDelegateDistributor
- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)scrollView {
    if (mgShouldBlockFeedRefresh()) {
        return mgScrollViewToTopWithoutRefresh(scrollView);
    }

    return %orig;
}
%end

// Swift class from IGHomeSundialFeedScrollOrchestrator.
%hook _TtC35IGHomeSundialFeedScrollOrchestrator35IGHomeSundialFeedScrollOrchestrator
- (BOOL)scrollViewShouldScrollToTop:(UIScrollView *)scrollView {
    if (mgShouldBlockFeedRefresh()) {
        return mgScrollViewToTopWithoutRefresh(scrollView);
    }

    return %orig;
}
%end

%end

void MGInstallDisableHomeButtonRefreshHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_disable_home_refresh"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDisableHomeButtonRefreshHooks);
    });
}
