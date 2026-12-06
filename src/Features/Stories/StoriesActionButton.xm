#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/Stories/MGStoryButtonPlacement.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Shared/Stories/MGStoryDynamicRange.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

static NSInteger const kMGStoriesActionButtonTag = 921343;

static id MGStorySectionControllerFromOverlay(UIView *overlayView) {
    MGStoryContext *sharedContext = MGStoryContextFromOverlay(overlayView);
    if (sharedContext.sectionController)
        return sharedContext.sectionController;
    NSArray<NSString *> *delegateSelectors = @[ @"mediaOverlayDelegate", @"retryDelegate", @"tappableOverlayDelegate", @"buttonDelegate" ];
    Class sectionControllerClass = MGStoryFullscreenSectionControllerClass();

    for (NSString *selectorName in delegateSelectors) {
        id delegate = MGObjectForSelector(overlayView, selectorName);
        if (!delegate)
            continue;
        if (!sectionControllerClass || [delegate isKindOfClass:sectionControllerClass])
            return delegate;
    }

    return nil;
}

static id MGStoryMediaFromOverlay(UIView *overlayView) {
    MGStoryContext *sharedContext = MGStoryContextFromOverlay(overlayView);
    if (sharedContext.media)
        return sharedContext.media;
    id sectionController = MGStorySectionControllerFromOverlay(overlayView);
    id media = MGObjectForSelector(sectionController, @"currentStoryItem");
    if (media)
        return media;

    UIViewController *ancestorController = [MGUtils viewControllerForAncestralView:overlayView];
    media = MGObjectForSelector(ancestorController, @"currentStoryItem");
    return media;
}

static UIViewController *MGStoryControllerFromOverlay(UIView *overlayView) {
    MGStoryContext *sharedContext = MGStoryContextFromOverlay(overlayView);
    if (sharedContext.viewerController)
        return sharedContext.viewerController;
    if (!overlayView)
        return nil;

    id ancestorController = MGObjectForSelector(overlayView, @"_viewControllerForAncestor");
    if ([ancestorController isKindOfClass:[UIViewController class]]) {
        return (UIViewController *)ancestorController;
    }

    return [MGUtils nearestViewControllerForView:overlayView];
}

static NSArray *MGStoryItemsFromCandidate(id candidate) {
    if (!candidate)
        return nil;

    for (NSString *selectorName in @[ @"items", @"storyItems", @"reelItems", @"mediaItems", @"allItems" ]) {
        id value = MGObjectForSelector(candidate, selectorName);
        if (!value)
            value = MGKVCObject(candidate, selectorName);
        NSArray *items = MGArrayFromCollection(value);
        if (items.count > 1)
            return items;
    }

    SEL cachedSelector = NSSelectorFromString(@"allItemsForTrayUsingCachedValue:");
    if ([candidate respondsToSelector:cachedSelector]) {
        @try {
            id value = ((id (*)(id, SEL, BOOL))objc_msgSend)(candidate, cachedSelector, YES);
            NSArray *items = MGArrayFromCollection(value);
            if (items.count > 1)
                return items;
        } @catch (__unused NSException *exception) {
        }
    }

    // Dynamic ivar fallback scanning
    for (Class cls = [candidate class]; cls && cls != [NSObject class]; cls = class_getSuperclass(cls)) {
        unsigned int ivarCount = 0;
        Ivar *ivars = class_copyIvarList(cls, &ivarCount);
        for (unsigned int i = 0; i < ivarCount; i++) {
            const char *typeEncoding = ivar_getTypeEncoding(ivars[i]);
            if (typeEncoding && typeEncoding[0] == '@') {
                const char *name = ivar_getName(ivars[i]);
                id value = [MGUtils getIvarForObj:candidate name:name];
                if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSOrderedSet class]] || [value isKindOfClass:[NSSet class]]) {
                    NSArray *arr = MGArrayFromCollection(value);
                    if (arr.count > 1) {
                        free(ivars);
                        return arr;
                    }
                }
            }
        }
        free(ivars);
    }

    return nil;
}

static id MGStoryMediaObjectFromCandidate(id candidate) {
    if (!candidate)
        return nil;
    for (NSString *selectorName in @[ @"media", @"storyItem", @"item", @"mediaItem", @"currentStoryItem" ]) {
        id value = MGObjectForSelector(candidate, selectorName);
        if (!value)
            value = MGKVCObject(candidate, selectorName);
        if (value && value != candidate)
            return value;
    }
    return candidate;
}

static id MGStoryBulkMediaFromOverlay(UIView *overlayView) {
    MGStoryContext *sharedContext = MGStoryContextFromOverlay(overlayView);
    if (sharedContext.allMedia.count > 1)
        return sharedContext.allMedia;
    id current = MGStoryMediaFromOverlay(overlayView);
    id sectionController = MGStorySectionControllerFromOverlay(overlayView);
    UIViewController *controller = MGStoryControllerFromOverlay(overlayView);
    id currentViewModel = MGObjectForSelector(controller, @"currentViewModel") ?: MGKVCObject(controller, @"currentViewModel");

    NSString *currentUserPK = MGStoryUserPKFromMediaObject(current);

    for (id candidate in @[ sectionController ?: (id)NSNull.null, currentViewModel ?: (id)NSNull.null, controller ?: (id)NSNull.null ]) {
        if (!candidate || candidate == (id)NSNull.null)
            continue;
        NSArray *items = MGStoryItemsFromCandidate(candidate);
        if (items.count <= 1)
            continue;

        NSMutableArray *resolvedMedia = [NSMutableArray array];
        for (id item in items) {
            id media = MGStoryMediaObjectFromCandidate(item);
            if (media) {
                if (currentUserPK) {
                    NSString *itemUserPK = MGStoryUserPKFromMediaObject(media);
                    if ([itemUserPK isEqualToString:currentUserPK]) {
                        [resolvedMedia addObject:media];
                    }
                } else {
                    [resolvedMedia addObject:media];
                }
            }
        }
        if (resolvedMedia.count > 1) {
            return [resolvedMedia copy];
        }
    }

    return current;
}

static MGActionButtonContext *MGStoriesActionContext(UIView *overlayView) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceStories;
    context.view = overlayView;
    context.controller = MGStoryControllerFromOverlay(overlayView);
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceStories);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceStories);
    context.mediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGStoryMediaFromOverlay(resolvedContext.view);
    };
    context.bulkMediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGStoryBulkMediaFromOverlay(resolvedContext.view);
    };
    context.currentIndexResolver = ^NSInteger(MGActionButtonContext *resolvedContext) {
        MGStoryContext *sharedContext = MGStoryContextFromOverlay(resolvedContext.view);
        return sharedContext ? sharedContext.currentIndex : 0;
    };
    return context;
}

// Frame match used only for deciding whether to reposition. Deliberately ignores
// hidden/alpha: during the iOS 26 menu morph UIKit hides the real button and
// animates a snapshot, and that transient state must not read as "needs placing".
static BOOL MGStoriesActionFrameMatches(UIButton *button, CGRect frame) {
    if (![button isKindOfClass:[UIButton class]] || !button.superview)
        return NO;
    return ABS(CGRectGetMinX(button.frame) - CGRectGetMinX(frame)) < 0.5 &&
           ABS(CGRectGetMinY(button.frame) - CGRectGetMinY(frame)) < 0.5 &&
           ABS(CGRectGetWidth(button.frame) - CGRectGetWidth(frame)) < 0.5 &&
           ABS(CGRectGetHeight(button.frame) - CGRectGetHeight(frame)) < 0.5;
}

static const void *kMGStoriesActionButtonMediaKey = &kMGStoriesActionButtonMediaKey;

static void MGInstallStoriesActionButton(UIView *overlayView) {
    if (!overlayView)
        return;

    if (MGIsDirectVisualViewerAncestor(overlayView)) {
        UIButton *existing = (UIButton *)[overlayView viewWithTag:kMGStoriesActionButtonTag];
        [existing removeFromSuperview];
        return;
    }

    UIButton *button = (UIButton *)[overlayView viewWithTag:kMGStoriesActionButtonTag];
    // While the menu opens or closes UIKit animates a stand-in for the button;
    // touching the real one here makes it vanish until the animation ends. The
    // dismissal completion asks for a fresh layout pass.
    if (MGActionButtonMenuIsTransitioning(button))
        return;
    if (![MGUtils getBoolPref:@"stories_action_btn"]) {
        [button removeFromSuperview];
        return;
    }

    CGFloat size = 44.0;
    CGRect expectedFrame = MGStoryFloatingButtonFrame(overlayView, size);
    if (CGRectIsEmpty(expectedFrame)) {
        [button removeFromSuperview];
        return;
    }

    id currentMedia = MGStoryMediaFromOverlay(overlayView);
    id lastMedia = button ? objc_getAssociatedObject(button, kMGStoriesActionButtonMediaKey) : nil;

    // CRITICAL (iOS 26 menu morph): while the menu opens or closes UIKit hides the
    // real button and animates a snapshot of it. Any write here (frame, hidden,
    // reconfigure, subview order) fights that animation and the button vanishes
    // until it ends. A placed, configured button showing the same media is left
    // alone, apart from the z-order fix below, which skips a hidden button.
    if (button && button.menu != nil && button.superview == overlayView &&
        MGStoriesActionFrameMatches(button, expectedFrame) && lastMedia == currentMedia) {
        // Instagram adds its bottom gradient to the overlay again when it
        // rebuilds the comments and footer area (returning to a story with
        // comments), which then draws over the button and darkens it. Stay on
        // top on every pass, like the other story buttons, except mid-morph.
        if (!button.hidden && button.alpha > 0.01 && overlayView.subviews.lastObject != button)
            [overlayView bringSubviewToFront:button];
        return;
    }

    button = MGActionButtonWithTag(overlayView, kMGStoriesActionButtonTag);
    button.translatesAutoresizingMaskIntoConstraints = YES;
    MGConfigureActionButton(button, MGStoriesActionContext(overlayView));
    objc_setAssociatedObject(button, kMGStoriesActionButtonMediaKey, currentMedia, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (button.hidden)
        return;

    button.frame = expectedFrame;
    MGApplyButtonStyle(button, MGActionButtonSourceStories);
    MGStoryApplyDynamicRangeToButton(button);
}

%group MGStoriesActionButtonHooks

%hook IGStoryFullscreenOverlayView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoriesActionButton.layoutSubviews");
    MGStorySetActiveOverlay((UIView *)self);
    MGInstallStoriesActionButton((UIView *)self);
}
%end

%hook IGStoryFullscreenHeaderView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"StoriesActionButton.layoutSubviews2");
    UIView *overlay = [(UIView *)self superview];
    if ([NSStringFromClass(overlay.class) containsString:@"IGStoryFullscreenOverlayView"]) {
        MGInstallStoriesActionButton(overlay);
    }
}
%end

%hook IGTapButton
- (void)setEDR:(_Bool)edr {
    %orig;
    if (edr) {
        for (UIView *w = (UIView *)self; w; w = w.superview) {
            if ([NSStringFromClass(w.class) containsString:@"IGStoryFullscreenOverlayView"]) {
                MGInstallStoriesActionButton(w);
                break;
            }
        }
    }
}
%end

%end

extern "C" void MGInstallStoriesActionButtonHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"stories_action_btn"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGStoriesActionButtonHooks);
    });
}
