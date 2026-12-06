#import "MGStrings.h"
#import <objc/message.h>
#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryOriginController.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/MediaPreview/MGMediaItem.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

extern "C" void MSHookMessageEx(Class cls, SEL sel, IMP replacement, IMP *result);

static NSInteger const kMGFeedActionButtonTag = 921341;
static const void *kMGFeedExpandLongPressMarkerAssocKey = &kMGFeedExpandLongPressMarkerAssocKey;
static const void *kMGFeedExpandLongPressDelegateAssocKey = &kMGFeedExpandLongPressDelegateAssocKey;
// Tracks which post the button was last configured for, so a recycled bar
// showing a NEW post triggers a reconfigure even though its layout is unchanged.
static const void *kMGFeedConfiguredMediaAssocKey = &kMGFeedConfiguredMediaAssocKey;

@interface IGFeedItemPageVideoCell : UICollectionViewCell
@end

static id MGFeedMediaForZoomFromView(UIView *view);
static BOOL MGFeedLongPressExpandEnabled(void);
static BOOL MGFeedMediaHasExpandableAsset(id media);
static BOOL MGFeedViewHasExpandableAsset(UIView *view);
static BOOL MGFeedShouldSuppressNativeLongPress(UIGestureRecognizer *gestureRecognizer);
static BOOL MGFeedShouldSuppressNativeLongPressFromHandler(id handler, UIGestureRecognizer *gestureRecognizer);

@interface MGFeedExpandLongPressDelegate : NSObject <UIGestureRecognizerDelegate>
@end

@implementation MGFeedExpandLongPressDelegate
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return MGFeedShouldSuppressNativeLongPress(gestureRecognizer);
}

// Reels shown in feed draw their author header (avatar, username, follow) inside
// the cell the expand recognizer is attached to. Without this the 0.3s expand
// press wins over the avatar's own long press, so story peek and profile photo
// zoom never fire there. Leave touches that land on such targets to their owners.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    UIView *host = gestureRecognizer.view;
    CGFloat hostArea = CGRectGetWidth(host.bounds) * CGRectGetHeight(host.bounds);
    for (UIView *view = touch.view; view && view != host; view = view.superview) {
        if ([view isKindOfClass:[UIControl class]])
            return NO;

        NSString *className = NSStringFromClass([view class]);
        for (NSString *fragment in @[ @"Avatar", @"ProfilePic", @"StoryRing", @"Header" ]) {
            if ([className rangeOfString:fragment].location != NSNotFound)
                return NO;
        }

        CGFloat area = CGRectGetWidth(view.bounds) * CGRectGetHeight(view.bounds);
        if (hostArea <= 0 || area >= hostArea * 0.25)
            continue;
        for (UIGestureRecognizer *other in view.gestureRecognizers) {
            if (other.enabled && [other isKindOfClass:[UILongPressGestureRecognizer class]])
                return NO;
        }
    }
    return YES;
}
@end

static BOOL MGFeedLongPressExpandEnabled(void) {
    return [MGUtils getBoolPref:@"feed_long_press_expand"];
}

static UIPageControl *MGPageControlInViewHierarchy(UIView *view) {
    if (!view)
        return nil;
    if ([view isKindOfClass:[UIPageControl class]])
        return (UIPageControl *)view;
    for (UIView *subview in view.subviews) {
        UIPageControl *pageControl = MGPageControlInViewHierarchy(subview);
        if (pageControl)
            return pageControl;
    }
    return nil;
}

static NSInteger MGIndexFromPageIndicatorObject(id indicator) {
    if (!indicator)
        return -1;
    if ([indicator isKindOfClass:[UIPageControl class]]) {
        return (NSInteger)((UIPageControl *)indicator).currentPage;
    }

    NSNumber *currentPageNumber = [MGUtils numericValueForObj:indicator selectorName:@"currentPage"];
    if (currentPageNumber)
        return currentPageNumber.integerValue;

    id currentPage = MGKVCObject(indicator, @"currentPage");
    NSString *pageString = MGStringFromValue(currentPage);
    return pageString.length > 0 ? pageString.integerValue : -1;
}

static NSInteger MGFeedCurrentIndexFromBarView(UIView *barView) {
    if (!barView)
        return -1;

    id delegate = MGObjectForSelector(barView, @"delegate");
    id nestedDelegate = MGObjectForSelector(delegate, @"delegate");
    id target = nestedDelegate ?: delegate;

    id pageCellState = [MGUtils getIvarForObj:target name:"_pageCellState"];
    NSNumber *stateIndex = [MGUtils numericValueForObj:pageCellState selectorName:@"currentPageIndex"];
    if (stateIndex && stateIndex.integerValue >= 0)
        return stateIndex.integerValue;
    stateIndex = [MGUtils numericValueForObj:pageCellState selectorName:@"currentIndex"];
    if (stateIndex && stateIndex.integerValue >= 0)
        return stateIndex.integerValue;

    NSNumber *delegatePage = [MGUtils numericValueForObj:delegate selectorName:@"pageControlCurrentPage"];
    if (delegatePage && delegatePage.integerValue >= 0)
        return delegatePage.integerValue;

    NSInteger pageControlIdx = MGIndexFromPageIndicatorObject(MGObjectForSelector(delegate, @"pageControl"));
    if (pageControlIdx >= 0)
        return pageControlIdx;

    for (NSString *selectorName in @[ @"pageControl", @"pageIndicator", @"carouselPageControl" ]) {
        NSInteger idx = MGIndexFromPageIndicatorObject(MGObjectForSelector(barView, selectorName));
        if (idx >= 0)
            return idx;
    }

    UIPageControl *localPageControl = MGPageControlInViewHierarchy(barView);
    if (localPageControl)
        return (NSInteger)localPageControl.currentPage;

    UIPageControl *superPageControl = MGPageControlInViewHierarchy(barView.superview);
    return superPageControl ? (NSInteger)superPageControl.currentPage : -1;
}

static id MGFeedMediaFromBarView(UIView *barView) {
    if (!barView)
        return nil;

    id delegate = MGObjectForSelector(barView, @"delegate");
    id nestedDelegate = MGObjectForSelector(delegate, @"delegate");
    id target = nestedDelegate ?: delegate;

    id media = [MGUtils getIvarForObj:target name:"_media"];
    if (!media)
        media = MGObjectForSelector(target, @"media");
    if (!media)
        media = MGKVCObject(target, @"media");

    id hierarchyMedia = MGFeedMediaForZoomFromView(barView);
    if (MGActionButtonCarouselChildren(hierarchyMedia).count > 0)
        return hierarchyMedia;
    if (MGActionButtonCarouselChildren(media).count > 0)
        return media;
    return media ?: hierarchyMedia;
}

// Cheap, allocation-free proxy for "which post is this bar showing" — the
// delegate's `_media` pointer. Used only for identity comparison (never
// dereferenced), so a recycled bar that swaps to a new post is detected without
// paying for the full media/entries resolution on every layout pass.
static id MGFeedBarMediaSignal(UIView *barView) {
    if (!barView)
        return nil;
    id delegate = MGObjectForSelector(barView, @"delegate");
    id nestedDelegate = MGObjectForSelector(delegate, @"delegate");
    id target = nestedDelegate ?: delegate;
    id media = [MGUtils getIvarForObj:target name:"_media"];
    if (!media)
        media = MGObjectForSelector(target, @"media");
    return media;
}

static UIView *MGFeedAnyButtonFromBarView(UIView *barView) {
    if (!barView)
        return nil;

    id saveIvar = [MGUtils getIvarForObj:barView name:"_saveButton"];
    if ([saveIvar isKindOfClass:[UIView class]])
        return (UIView *)saveIvar;

    for (NSString *selectorName in @[ @"sendButton", @"commentButton", @"likeButton", @"saveButton" ]) {
        id candidate = MGObjectForSelector(barView, selectorName);
        if ([candidate isKindOfClass:[UIView class]])
            return (UIView *)candidate;
    }

    return nil;
}

static CGRect MGFeedAnyButtonFrameFromBarView(UIView *barView) {
    UIView *anyButton = MGFeedAnyButtonFromBarView(barView);
    return anyButton ? anyButton.frame : CGRectMake(0.0, 0.0, 40.0, 48.0);
}

static UIView *MGFeedFirstRightButtonFromBarView(UIView *barView) {
    if (!barView)
        return nil;

    for (NSString *selectorName in @[ @"visualSearchButton", @"saveButton" ]) {
        id candidate = MGObjectForSelector(barView, selectorName);
        if ([candidate isKindOfClass:[UIView class]]) {
            UIView *view = (UIView *)candidate;
            if (!view.hidden && view.superview)
                return view;
        }
    }

    for (NSString *ivarName in @[ @"_visualSearchButton", @"_saveButton" ]) {
        id candidate = [MGUtils getIvarForObj:barView name:ivarName.UTF8String];
        if ([candidate isKindOfClass:[UIView class]]) {
            UIView *view = (UIView *)candidate;
            if (!view.hidden && view.superview)
                return view;
        }
    }

    return nil;
}

static UIView *MGFeedCellAncestorForView(UIView *view) {
    UIView *walker = view;
    NSInteger depth = 0;
    while (walker && depth < 16) {
        for (NSString *className in @[ @"IGFeedItemMediaCell", @"IGFeedItemPageCell", @"IGModernFeedVideoCell", @"IGModernFeedVideoCell.IGModernFeedVideoCell" ]) {
            Class cls = NSClassFromString(className);
            if (cls && [walker isKindOfClass:cls])
                return walker;
        }
        walker = walker.superview;
        depth++;
    }
    return nil;
}

static UICollectionView *MGFeedOuterCollectionView(UIView *view) {
    UIView *walker = view;
    NSInteger depth = 0;
    while (walker && depth < 16) {
        if ([walker isKindOfClass:[UICollectionView class]]) {
            NSString *className = NSStringFromClass([walker class]);
            if (![className containsString:@"Carousel"] && ![className containsString:@"Page"]) {
                return (UICollectionView *)walker;
            }
        }
        walker = walker.superview;
        depth++;
    }
    return nil;
}

static NSInteger MGFeedSectionForViewInCollection(UIView *view, UICollectionView *collectionView) {
    if (!view || !collectionView)
        return -1;
    UIView *walker = view;
    NSInteger depth = 0;
    while (walker && depth < 16) {
        if ([walker isKindOfClass:[UICollectionViewCell class]]) {
            NSIndexPath *indexPath = [collectionView indexPathForCell:(UICollectionViewCell *)walker];
            if (indexPath)
                return indexPath.section;
        }
        walker = walker.superview;
        depth++;
    }
    return -1;
}

static id MGFeedMediaFromCellByIntrospection(UICollectionViewCell *cell, Class mediaClass) {
    if (!cell || !mediaClass)
        return nil;

    unsigned int count = 0;
    Class currentClass = object_getClass(cell);
    while (currentClass && currentClass != [UICollectionViewCell class]) {
        Ivar *ivars = class_copyIvarList(currentClass, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || type[0] != '@')
                continue;
            @try {
                id value = object_getIvar(cell, ivars[i]);
                if (value && [value isKindOfClass:mediaClass]) {
                    if (ivars)
                        free(ivars);
                    return value;
                }
            } @catch (__unused NSException *exception) {
            }
        }
        if (ivars)
            free(ivars);
        currentClass = class_getSuperclass(currentClass);
    }

    if ([cell respondsToSelector:@selector(mediaCellFeedItem)]) {
        id media = ((id (*)(id, SEL))objc_msgSend)(cell, @selector(mediaCellFeedItem));
        if (media && [media isKindOfClass:mediaClass])
            return media;
    }

    for (NSString *selectorName in @[ @"post", @"pagePhotoPost", @"pageVideoPost", @"media" ]) {
        id media = MGObjectForSelector(cell, selectorName);
        if (media && [media isKindOfClass:mediaClass])
            return media;
    }

    return nil;
}

static id MGFeedMediaForZoomFromView(UIView *view) {
    Class mediaClass = NSClassFromString(@"IGMedia");
    if (!view || !mediaClass)
        return nil;

    UICollectionView *collectionView = MGFeedOuterCollectionView(view);
    if (!collectionView)
        return nil;

    NSInteger section = MGFeedSectionForViewInCollection(view, collectionView);
    if (section < 0)
        return nil;

    for (UICollectionViewCell *cell in collectionView.visibleCells) {
        NSIndexPath *indexPath = [collectionView indexPathForCell:cell];
        if (!indexPath || indexPath.section != section)
            continue;

        NSString *className = NSStringFromClass([cell class]);
        if (![className containsString:@"Photo"] &&
            ![className containsString:@"Video"] &&
            ![className containsString:@"Media"] &&
            ![className containsString:@"Page"]) {
            continue;
        }

        id media = MGFeedMediaFromCellByIntrospection(cell, mediaClass);
        if (media)
            return media;
    }

    return nil;
}

static NSInteger MGFeedCarouselPageIndexFromView(UIView *view) {
    UICollectionView *collectionView = MGFeedOuterCollectionView(view);
    if (!collectionView)
        return 0;

    NSInteger section = MGFeedSectionForViewInCollection(view, collectionView);
    if (section < 0)
        return 0;

    for (UICollectionViewCell *cell in collectionView.visibleCells) {
        NSIndexPath *indexPath = [collectionView indexPathForCell:cell];
        if (!indexPath || indexPath.section != section)
            continue;
        if (![NSStringFromClass([cell class]) containsString:@"Page"])
            continue;

        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:cell];
        NSInteger scanned = 0;
        while (queue.count > 0 && scanned < 100) {
            UIView *current = queue.firstObject;
            [queue removeObjectAtIndex:0];
            scanned++;

            if ([current isKindOfClass:[UIScrollView class]] && current != collectionView) {
                UIScrollView *scrollView = (UIScrollView *)current;
                CGFloat pageWidth = scrollView.bounds.size.width;
                if (pageWidth > 100.0 && scrollView.contentSize.width > pageWidth * 1.5) {
                    return (NSInteger)llround(scrollView.contentOffset.x / pageWidth);
                }
            }

            for (UIView *subview in current.subviews) {
                [queue addObject:subview];
            }
        }
    }

    return 0;
}

static NSArray *MGFeedCarouselChildren(id media) {
    return MGActionButtonCarouselChildren(media);
}

static BOOL MGFeedIsCarouselMedia(id media) {
    if (!media)
        return NO;

    if ([media respondsToSelector:@selector(isCarousel)]) {
        @try {
            if (((BOOL (*)(id, SEL))objc_msgSend)(media, @selector(isCarousel))) {
                return YES;
            }
        } @catch (__unused NSException *exception) {
        }
    }

    if ([media respondsToSelector:@selector(mediaType)]) {
        @try {
            if (((NSInteger (*)(id, SEL))objc_msgSend)(media, @selector(mediaType)) == 8) {
                return YES;
            }
        } @catch (__unused NSException *exception) {
        }
    }

    return MGFeedCarouselChildren(media).count > 0;
}

static BOOL MGFeedMediaHasExpandableAsset(id media) {
    if (!media)
        return NO;

    if (MGFeedIsCarouselMedia(media)) {
        for (id child in MGFeedCarouselChildren(media)) {
            NSURL *videoURL = [MGUtils getVideoUrlForMedia:(IGMedia *)child];
            NSURL *photoURL = [MGUtils getPhotoUrlForMedia:(IGMedia *)child];
            if (videoURL || photoURL)
                return YES;
        }
    }

    NSURL *videoURL = [MGUtils getVideoUrlForMedia:(IGMedia *)media];
    NSURL *photoURL = [MGUtils getPhotoUrlForMedia:(IGMedia *)media];
    return videoURL || photoURL;
}

static BOOL MGFeedViewHasExpandableAsset(UIView *view) {
    if (!view.window)
        return NO;
    id media = MGFeedMediaForZoomFromView(view);
    return MGFeedMediaHasExpandableAsset(media);
}

static BOOL MGFeedShouldSuppressNativeLongPress(UIGestureRecognizer *gestureRecognizer) {
    if (!MGFeedLongPressExpandEnabled() || !gestureRecognizer)
        return NO;
    return MGFeedViewHasExpandableAsset(gestureRecognizer.view);
}

static BOOL MGFeedShouldSuppressNativeLongPressFromHandler(id handler, UIGestureRecognizer *gestureRecognizer) {
    if (MGFeedShouldSuppressNativeLongPress(gestureRecognizer))
        return YES;
    if (!MGFeedLongPressExpandEnabled() || !handler)
        return NO;

    for (NSString *ivarName in @[ @"eligibleView", @"cell", @"_eligibleView", @"_cell" ]) {
        id candidate = [MGUtils getIvarForObj:handler name:ivarName.UTF8String];
        if ([candidate isKindOfClass:[UIView class]] &&
            MGFeedViewHasExpandableAsset((UIView *)candidate)) {
            return YES;
        }
    }
    return NO;
}

static MGGallerySaveMetadata *MGFeedMetadataForMedia(id media) {
    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = (int16_t)MGGallerySourceFeed;
    [MGGalleryOriginController populateMetadata:metadata fromMedia:media];
    return metadata;
}

static MGGallerySaveMetadata *MGFeedMetadataForMediaWithUsernameFallback(id media, NSString *username) {
    MGGallerySaveMetadata *metadata = MGFeedMetadataForMedia(media);
    if (metadata.sourceUsername.length == 0 && username.length > 0) {
        metadata.sourceUsername = username;
        [MGGalleryOriginController populateProfileMetadata:metadata username:username user:nil];
    }
    return metadata;
}

static id MGFeedPostObjectFromFeedCell(UIView *feedCell) {
    if (!feedCell)
        return nil;
    id post = MGObjectForSelector(feedCell, @"post");
    if (post)
        return post;
    post = MGObjectForSelector(feedCell, @"mediaCellFeedItem");
    if (post)
        return post;
    post = MGObjectForSelector(feedCell, @"media");
    if (post)
        return post;
    return [MGUtils getIvarForObj:feedCell name:"_post"];
}

static NSString *MGFeedCaptionForContext(MGActionButtonContext *context, id media, NSArray *entries, NSInteger currentIndex) {
    NSString *caption = MGCaptionFromMediaObject(media);
    if (caption.length > 0)
        return caption;
    NSInteger idx = MAX(0, MIN((NSInteger)entries.count - 1, currentIndex));
    if (entries.count > 0) {
        id entryMedia = [entries[idx] valueForKey:@"mediaObject"];
        caption = MGCaptionFromMediaObject(entryMedia);
    }
    return caption;
}

static BOOL MGFeedTriggerRepost(MGActionButtonContext *context) {
    UIView *barView = context.view;
    UIResponder *responder = barView;
    Class feedCellClass = NSClassFromString(@"IGFeedItemUFICell");
    while (responder && !(feedCellClass && [responder isKindOfClass:feedCellClass])) {
        responder = [responder nextResponder];
    }
    if (!responder || ![responder respondsToSelector:@selector(UFIButtonBarDidTapOnRepost:)]) {
        return NO;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(responder, @selector(UFIButtonBarDidTapOnRepost:), barView);
    return YES;
}

static MGActionButtonContext *MGFeedActionContext(UIView *barView) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceFeed;
    context.view = barView;
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceFeed);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceFeed);
    context.mediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGFeedMediaFromBarView(resolvedContext.view);
    };
    context.bulkMediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGFeedMediaFromBarView(resolvedContext.view);
    };
    context.currentIndexResolver = ^NSInteger(MGActionButtonContext *resolvedContext) {
        // Prefer the carousel's scroll-offset page index — the same signal the
        // Expand path uses, which reliably tracks the visible slide. Fall back to
        // the bar/page-control state only when the scroll index is 0 (either
        // genuinely page 0 or no inner carousel found).
        NSInteger scrollIndex = MGFeedCarouselPageIndexFromView(resolvedContext.view);
        if (scrollIndex > 0)
            return scrollIndex;
        NSInteger barIndex = MGFeedCurrentIndexFromBarView(resolvedContext.view);
        return barIndex >= 0 ? barIndex : scrollIndex;
    };
    context.captionResolver = ^NSString *(MGActionButtonContext *resolvedContext, id media, NSArray *entries, NSInteger currentIndex) {
        return MGFeedCaptionForContext(resolvedContext, media, entries, currentIndex);
    };
    context.repostHandler = ^BOOL(MGActionButtonContext *resolvedContext) {
        return MGFeedTriggerRepost(resolvedContext);
    };
    return context;
}

static BOOL MGFeedActionFrameMatches(UIButton *button, CGRect frame) {
    if (![button isKindOfClass:[UIButton class]] || button.hidden || !button.superview)
        return NO;
    return ABS(CGRectGetMinX(button.frame) - CGRectGetMinX(frame)) < 0.5 &&
           ABS(CGRectGetMinY(button.frame) - CGRectGetMinY(frame)) < 0.5 &&
           ABS(CGRectGetWidth(button.frame) - CGRectGetWidth(frame)) < 0.5 &&
           ABS(CGRectGetHeight(button.frame) - CGRectGetHeight(frame)) < 0.5;
}

static void MGInstallFeedActionButton(UIView *barView) {
    if (!barView)
        return;

    UIButton *button = (UIButton *)[barView viewWithTag:kMGFeedActionButtonTag];
    if (![MGUtils getBoolPref:@"feed_action_btn"]) {
        [button removeFromSuperview];
        return;
    }

    UIView *anyButton = MGFeedAnyButtonFromBarView(barView);
    UIView *firstRightButton = MGFeedFirstRightButtonFromBarView(barView);
    if (!anyButton || !firstRightButton) {
        [button removeFromSuperview];
        return;
    }

    BOOL isCountsView = [barView isKindOfClass:NSClassFromString(@"IGUFIInteractionCountsView")];
    CGFloat width = 40.0;
    CGRect expectedFrame;

    if (isCountsView) {
        CGRect anyFrame = anyButton.frame;
        width = CGRectGetWidth(anyFrame) > 0.0 ? CGRectGetWidth(anyFrame) : 40.0;
        expectedFrame = CGRectMake(CGRectGetMinX(firstRightButton.frame) - width,
                                   CGRectGetMinY(anyFrame) + 2.0,
                                   width,
                                   CGRectGetHeight(anyFrame));
    } else {
        UIView *anyColumnView = (anyButton.superview == barView) ? anyButton : anyButton.superview;
        UIView *rightColumnView = (firstRightButton.superview == barView) ? firstRightButton : firstRightButton.superview;

        CGRect anyColumnFrame = [anyColumnView.superview convertRect:anyColumnView.frame toView:barView];
        CGRect rightColumnFrame = [rightColumnView.superview convertRect:rightColumnView.frame toView:barView];

        width = CGRectGetWidth(anyColumnFrame) > 0.0 ? CGRectGetWidth(anyColumnFrame) : 40.0;
        expectedFrame = CGRectMake(CGRectGetMinX(rightColumnFrame) - width,
                                   CGRectGetMinY(anyColumnFrame),
                                   width,
                                   CGRectGetHeight(anyColumnFrame));
    }
    // Reconfigure when EITHER the layout OR the resolved post changed. Gating on
    // the frame alone left a recycled bar (same layout, new post) showing the
    // previous post's menu — the actual cause of "video shows photo actions": the
    // menu was simply never rebuilt for the new item. The post-change check is a
    // cheap pointer compare; MGConfigureActionButton still has its own
    // signature short-circuit for the genuinely-unchanged case.
    id barMedia = MGFeedBarMediaSignal(barView);
    id lastConfiguredMedia = objc_getAssociatedObject(button, kMGFeedConfiguredMediaAssocKey);
    if (button && MGFeedActionFrameMatches(button, expectedFrame) && barMedia == lastConfiguredMedia)
        return;

    button = MGActionButtonWithTag(barView, kMGFeedActionButtonTag);
    button.translatesAutoresizingMaskIntoConstraints = YES;
    MGConfigureActionButton(button, MGFeedActionContext(barView));
    objc_setAssociatedObject(button, kMGFeedConfiguredMediaAssocKey, barMedia, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (button.hidden)
        return;

    button.frame = expectedFrame;
    MGApplyButtonStyle(button, MGActionButtonSourceFeed);
}

static BOOL MGFeedViewIsNearbyMediaContainer(UIView *candidate, UIView *sourceView) {
    if (!candidate || !sourceView)
        return NO;
    if (candidate == sourceView)
        return YES;

    NSString *className = NSStringFromClass([candidate class]);
    for (NSString *fragment in @[ @"Feed", @"Media", @"Photo", @"Video", @"Page", @"Carousel" ]) {
        if ([className containsString:fragment])
            return YES;
    }
    return NO;
}

static void MGRequireNativeLongPressRecognizersToFail(UIView *view, UILongPressGestureRecognizer *mgLongPress) {
    if (!view || !mgLongPress)
        return;

    UIView *walker = view;
    NSInteger depth = 0;
    while (walker && depth < 10) {
        if (MGFeedViewIsNearbyMediaContainer(walker, view)) {
            for (UIGestureRecognizer *gesture in walker.gestureRecognizers) {
                if (gesture == mgLongPress)
                    continue;
                if (![gesture isKindOfClass:[UILongPressGestureRecognizer class]])
                    continue;
                if (objc_getAssociatedObject(gesture, kMGFeedExpandLongPressMarkerAssocKey))
                    continue;
                [gesture requireGestureRecognizerToFail:mgLongPress];
            }
        }

        if ([walker isKindOfClass:[UICollectionView class]] || [walker isKindOfClass:[UITableView class]]) {
            break;
        }
        walker = walker.superview;
        depth++;
    }
}

static void MGAddFeedExpandLongPressIfNeeded(UIView *view, SEL action) {
    if (!MGFeedLongPressExpandEnabled() || !view || !action)
        return;

    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if ([gesture isKindOfClass:[UILongPressGestureRecognizer class]] &&
            objc_getAssociatedObject(gesture, kMGFeedExpandLongPressMarkerAssocKey)) {
            MGRequireNativeLongPressRecognizersToFail(view, (UILongPressGestureRecognizer *)gesture);
            return;
        }
    }

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:view action:action];
    longPress.minimumPressDuration = 0.3;
    longPress.cancelsTouchesInView = NO;
    MGFeedExpandLongPressDelegate *delegate = [[MGFeedExpandLongPressDelegate alloc] init];
    longPress.delegate = delegate;
    [view addGestureRecognizer:longPress];
    objc_setAssociatedObject(longPress, kMGFeedExpandLongPressMarkerAssocKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(longPress, kMGFeedExpandLongPressDelegateAssocKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGRequireNativeLongPressRecognizersToFail(view, longPress);
}

static void MGHandleFeedExpandLongPress(UIView *view, UILongPressGestureRecognizer *sender) {
    if (!MGFeedLongPressExpandEnabled() || !view || !sender || sender.state != UIGestureRecognizerStateBegan || !view.window)
        return;

    id media = MGFeedMediaForZoomFromView(view);
    if (!media)
        return;

    NSString *username = MGUsernameFromMediaObject(media);
    MGGallerySaveMetadata *metadata = MGFeedMetadataForMediaWithUsernameFallback(media, username);

    if (MGFeedIsCarouselMedia(media)) {
        NSArray *children = MGFeedCarouselChildren(media);
        NSMutableArray<MGMediaItem *> *items = [NSMutableArray array];
        NSInteger index = 0;
        for (id child in children) {
            NSURL *videoURL = [MGUtils getVideoUrlForMedia:(IGMedia *)child];
            NSURL *photoURL = [MGUtils getPhotoUrlForMedia:(IGMedia *)child];
            if (!videoURL && !photoURL) {
                index++;
                continue;
            }

            MGMediaItem *item = [MGMediaItem itemWithFileURL:(videoURL ?: photoURL)];
            item.mediaType = videoURL ? MGMediaItemTypeVideo : MGMediaItemTypeImage;
            item.gallerySaveSource = MGGallerySourceFeed;
            item.galleryMetadata = MGFeedMetadataForMediaWithUsernameFallback(child, username);
            if (child != media) {
                [MGGalleryOriginController populateMetadata:item.galleryMetadata fromMedia:media];
                if (children.count > 1) {
                    item.galleryMetadata.sourceMediaURLString = [MGUtils appendImgIndex:index toURLString:item.galleryMetadata.sourceMediaURLString];
                }
            }
            item.sourceMediaObject = child;
            item.parentMediaObject = media;
            if (username.length > 0)
                item.title = username;
            [items addObject:item];
            index++;
        }

        if (items.count > 0) {
            NSInteger index = MGFeedCarouselPageIndexFromView(view);
            if (index < 0 || index >= (NSInteger)items.count)
                index = 0;
            // The long press is felt, not announced: the viewer opening is the confirmation.
            MGNotificationTriggerHaptic(kMGActionExpand, MGNotificationToneInfo);
            [MGFullScreenMediaPlayer showMediaItems:items
                                     startingAtIndex:index
                                            metadata:metadata
                                      playbackSource:MGFullScreenPlaybackSourceFeed
                                          sourceView:view
                                          controller:[MGUtils viewControllerForAncestralView:view]
                                       pausePlayback:nil
                                      resumePlayback:nil];
            return;
        }
    }

    NSURL *videoURL = [MGUtils getVideoUrlForMedia:(IGMedia *)media];
    NSURL *photoURL = [MGUtils getPhotoUrlForMedia:(IGMedia *)media];
    if (!videoURL && !photoURL)
        return;

    MGMediaItem *item = [MGMediaItem itemWithFileURL:(videoURL ?: photoURL)];
    item.mediaType = videoURL ? MGMediaItemTypeVideo : MGMediaItemTypeImage;
    item.gallerySaveSource = MGGallerySourceFeed;
    item.galleryMetadata = metadata;
    item.sourceMediaObject = media;
    item.parentMediaObject = media;
    if (username.length > 0)
        item.title = username;

    MGNotificationTriggerHaptic(kMGActionExpand, MGNotificationToneInfo);
    [MGFullScreenMediaPlayer showMediaItems:@[ item ]
                             startingAtIndex:0
                                    metadata:metadata
                              playbackSource:MGFullScreenPlaybackSourceFeed
                                  sourceView:view
                                  controller:[MGUtils viewControllerForAncestralView:view]
                               pausePlayback:nil
                              resumePlayback:nil];
}

static void MGExpandFeedLongPressAction(id self, SEL _cmd, UILongPressGestureRecognizer *sender) {
    MGHandleFeedExpandLongPress((UIView *)self, sender);
}

static void (*orig_singleFeedMoreMenuLongPress)(id, SEL, UIGestureRecognizer *);
static void MGHookedSingleFeedMoreMenuLongPress(id self, SEL _cmd, UIGestureRecognizer *gestureRecognizer) {
    if (gestureRecognizer.state == UIGestureRecognizerStateBegan &&
        MGFeedShouldSuppressNativeLongPressFromHandler(self, gestureRecognizer)) {
        return;
    }
    if (orig_singleFeedMoreMenuLongPress) {
        orig_singleFeedMoreMenuLongPress(self, _cmd, gestureRecognizer);
    }
}

static void MGInstallNativeFeedLongPressSuppressionHooks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class singleFeedHandler = objc_getClass("IGFeedLongPressOrchestrator.IGSingleFeedMoreMenuLongPressHandler");
        SEL handleLongPress = @selector(handleLongPress:);
        if (singleFeedHandler && class_getInstanceMethod(singleFeedHandler, handleLongPress)) {
            MSHookMessageEx(singleFeedHandler,
                            handleLongPress,
                            (IMP)MGHookedSingleFeedMoreMenuLongPress,
                            (IMP *)&orig_singleFeedMoreMenuLongPress);
        }
    });
}

static void (*orig_swiftModernFeedVideo_didMove)(id, SEL);
static void (*orig_swiftModernFeedVideo_layout)(id, SEL);

static void MGHookSwiftModernFeedVideoDidMove(id self, SEL _cmd) {
    if (orig_swiftModernFeedVideo_didMove)
        orig_swiftModernFeedVideo_didMove(self, _cmd);
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

static void MGHookSwiftModernFeedVideoLayout(id self, SEL _cmd) {
    if (orig_swiftModernFeedVideo_layout)
        orig_swiftModernFeedVideo_layout(self, _cmd);
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%group MGFeedActionButtonHooks

%hook IGFeedPhotoView
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGFeedItemVideoView
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGFeedItemMediaCell
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_mediaCell_handleExpandLongPress:));
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"FeedActionButton.layoutSubviews");
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_mediaCell_handleExpandLongPress:));
}

%new - (void)mg_mediaCell_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGModernFeedVideoCell
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"FeedActionButton.layoutSubviews2");
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGPageMediaView
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGFeedItemPagePhotoCell
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGFeedItemPageVideoCell
- (void)didMoveToSuperview {
    %orig;
    MGAddFeedExpandLongPressIfNeeded((UIView *)self, @selector(mg_handleExpandLongPress:));
}

%new - (void)mg_handleExpandLongPress:(UILongPressGestureRecognizer *)sender {
MGHandleFeedExpandLongPress((UIView *)self, sender);
}
%end

%hook IGUFIButtonBarView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"FeedActionButton.layoutSubviews3");
    MGInstallFeedActionButton((UIView *)self);
}
%end

%hook IGUFIInteractionCountsView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"FeedActionButton.layoutSubviews4");
    MGInstallFeedActionButton((UIView *)self);
}
%end

%end

extern "C" void MGInstallFeedActionButtonHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"feed_action_btn"] &&
        ![MGUtils getBoolPref:@"feed_long_press_expand"]) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGFeedActionButtonHooks,
                       IGPageMediaView = MGResolveIGClass(@"IGFeedItemPageCell.IGPageMediaView", @"IGPageMediaView"),
                       IGFeedItemPagePhotoCell = MGResolveIGClass(@"IGFeedItemPageCell.IGFeedItemPagePhotoCell", @"IGFeedItemPagePhotoCell"));
        MGInstallNativeFeedLongPressSuppressionHooks();

        Class modernObjCName = objc_getClass("IGModernFeedVideoCell");
        Class modernSwiftRuntime = objc_getClass("IGModernFeedVideoCell.IGModernFeedVideoCell");
        if (modernSwiftRuntime && modernSwiftRuntime != modernObjCName) {
            class_addMethod(modernSwiftRuntime, @selector(mg_handleExpandLongPress:), (IMP)MGExpandFeedLongPressAction, "v@:@");
            MSHookMessageEx(modernSwiftRuntime, @selector(didMoveToSuperview), (IMP)MGHookSwiftModernFeedVideoDidMove, (IMP *)&orig_swiftModernFeedVideo_didMove);
            MSHookMessageEx(modernSwiftRuntime, @selector(layoutSubviews), (IMP)MGHookSwiftModernFeedVideoLayout, (IMP *)&orig_swiftModernFeedVideo_layout);
        }
    });
}
