#import <objc/message.h>
#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

static NSInteger const kMGReelsActionButtonTag = 921342;
static const void *kMGReelsActionBottomConstraintAssocKey = &kMGReelsActionBottomConstraintAssocKey;
static const void *kMGReelsActionCenterXConstraintAssocKey = &kMGReelsActionCenterXConstraintAssocKey;
static const void *kMGReelsActionWidthConstraintAssocKey = &kMGReelsActionWidthConstraintAssocKey;
static const void *kMGReelsActionHeightConstraintAssocKey = &kMGReelsActionHeightConstraintAssocKey;
static const void *kMGReelsActionButtonMediaKey = &kMGReelsActionButtonMediaKey;
static const void *kMGReelsActionButtonCarouselIndexKey = &kMGReelsActionButtonCarouselIndexKey;
static CGFloat const kMGReelsActionButtonSize = 44.0;
static CGFloat const kMGReelsActionButtonBottomOffset = -5.0;

// Instagram changes the native reel-UFI tint when the current media enters or
// leaves HDR/EDR. Reuse that tint instead of pinning MartyGram's icon to white.
static UIColor *MGReelsNativeUFIColor(UIView *verticalUFIView) {
    if (!verticalUFIView)
        return UIColor.whiteColor;

    id likeButton = nil;
    SEL selector = @selector(ufiLikeButton);
    if ([verticalUFIView respondsToSelector:selector]) {
        likeButton = ((id (*)(id, SEL))objc_msgSend)(verticalUFIView, selector);
    }

    if (![likeButton isKindOfClass:[UIButton class]])
        return UIColor.whiteColor;

    UIButton *like = (UIButton *)likeButton;
    UIColor *tint = like.imageView.tintColor ?: like.tintColor;
    return tint ?: UIColor.whiteColor;
}

static void MGApplyReelsNativeUFIColor(UIButton *button, UIColor *color) {
    if (![button isKindOfClass:[UIButton class]])
        return;

    color = color ?: UIColor.whiteColor;
    // Instagram's UFI icon is EDR-capable. MartyGram's icon is nested inside
    // MGChromeCanvas, so opt the custom layers into the same compositing path.
    MGChromeEnableExtendedDynamicRangeContent(button);
    button.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    button.tintColor = color;

    UIImageView *buttonImageView = button.imageView;
    if (buttonImageView) {

        buttonImageView.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        buttonImageView.tintColor = color;
        UIImage *image = buttonImageView.image;
        if (image && image.renderingMode != UIImageRenderingModeAlwaysTemplate)
            buttonImageView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }

    // MartyGram action buttons use a private icon view so bundled Instagram icons
    // and SF Symbols share the same chrome. Keep that path in sync as well.
    if ([button isKindOfClass:[MGChromeButton class]]) {
        MGChromeButton *chromeButton = (MGChromeButton *)button;
        chromeButton.iconTint = color;

        chromeButton.iconView.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        chromeButton.iconView.tintColor = color;
        UIImage *image = chromeButton.iconView.image;
        if (image && image.renderingMode != UIImageRenderingModeAlwaysTemplate)
            chromeButton.iconView.image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    }
}

// MARK: - View hierarchy helpers

// MARK: - Deterministic resolution from IGUnifiedVideoCollectionView (Layer 2)

/// Walk up from `view` to find the paging collection view that holds all reel cells.
static UICollectionView *MGReelsFindPagingCollectionView(UIView *view) {
    Class pagingClass = NSClassFromString(@"IGUnifiedVideoCollectionView");
    if (!pagingClass)
        return nil;
    UIView *current = view.superview;
    for (NSInteger depth = 0; current && depth < 30; depth++) {
        if ([current isKindOfClass:pagingClass])
            return (UICollectionView *)current;
        current = current.superview;
    }
    return nil;
}

/// Given the paging collection view, find the currently visible reel cell
/// using contentOffset + cell height. Returns a UICollectionViewCell that is
/// an IGSundialViewerVideoCell, CarouselCell, or PhotoCell.
static UICollectionViewCell *MGReelsCurrentCellFromPagingView(UICollectionView *pagingView) {
    if (!pagingView)
        return nil;

    CGFloat pageHeight = pagingView.bounds.size.height;
    if (pageHeight <= 0)
        return nil;

    // Center-point heuristic: find the cell whose center is closest to the
    // collection view's visible center.
    CGFloat centerY = pagingView.contentOffset.y + pageHeight / 2.0;

    NSArray<UICollectionViewCell *> *visibleCells = pagingView.visibleCells;
    UICollectionViewCell *bestCell = nil;
    CGFloat bestDistance = CGFLOAT_MAX;

    for (UICollectionViewCell *cell in visibleCells) {
        CGFloat cellCenterY = CGRectGetMidY(cell.frame);
        CGFloat distance = ABS(cellCenterY - centerY);
        if (distance < bestDistance) {
            bestDistance = distance;
            bestCell = cell;
        }
    }

    return bestCell;
}

/// Read the media ivar (_mediaPassthrough) from a known cell type.
/// Falls back to scanning all object-typed ivars for IGMedia.
static id MGReelsMediaFromCell(UICollectionViewCell *cell) {
    if (!cell)
        return nil;

    // Fast path: read _mediaPassthrough directly (present on both VideoCell and CarouselCell)
    Ivar mediaPTIvar = class_getInstanceVariable([cell class], "_mediaPassthrough");
    if (mediaPTIvar) {
        const char *type = ivar_getTypeEncoding(mediaPTIvar);
        if (type && type[0] == '@') {
            @try {
                id media = object_getIvar(cell, mediaPTIvar);
                if (media) {
                    return media;
                }
            } @catch (__unused NSException *exception) {
            }
        }
    }

    // Fallback: scan ivars for IGMedia
    Class mediaClass = NSClassFromString(@"IGMedia");
    if (!mediaClass)
        return nil;

    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList([cell class], &count);
    id found = nil;
    for (unsigned int i = 0; i < count; i++) {
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (!type || type[0] != '@')
            continue;
        @try {
            id value = object_getIvar(cell, ivars[i]);
            if (value && [value isKindOfClass:mediaClass]) {
                found = value;
                break;
            }
        } @catch (__unused NSException *exception) {
        }
    }
    if (ivars)
        free(ivars);
    return found;
}

// MARK: - Carousel helpers

static NSArray *MGReelsCarouselChildren(id parentMedia) {
    return MGActionButtonCarouselChildren(parentMedia);
}

/// Read the carousel's current page index from a **specific** carousel cell.
/// Only reads ivars from the cell we deterministically found — never from a BFS result.
static NSInteger MGReelsCarouselCurrentIndex(UICollectionViewCell *carouselCell, id parentMedia) {
    if (!carouselCell || !parentMedia)
        return -1;

    NSArray *children = MGReelsCarouselChildren(parentMedia);
    if (children.count == 0)
        return -1;
    if (children.count == 1)
        return 0;

    NSInteger currentIdx = 0;
    Ivar idxIvar = class_getInstanceVariable([carouselCell class], "_currentIndex");
    if (idxIvar) {
        ptrdiff_t offset = ivar_getOffset(idxIvar);
        currentIdx = *(NSInteger *)((char *)(__bridge void *)carouselCell + offset);
    }

    if (!idxIvar || currentIdx == 0) {
        Ivar fracIvar = class_getInstanceVariable([carouselCell class], "_currentFractionalIndex");
        if (fracIvar) {
            ptrdiff_t offset = ivar_getOffset(fracIvar);
            double fractionalIndex = *(double *)((char *)(__bridge void *)carouselCell + offset);
            NSInteger roundedIdx = (NSInteger)round(fractionalIndex);
            if (roundedIdx > 0)
                currentIdx = roundedIdx;
        }
    }

    Ivar collectionViewIvar = class_getInstanceVariable([carouselCell class], "_collectionView");
    if (collectionViewIvar) {
        UICollectionView *cv = object_getIvar(carouselCell, collectionViewIvar);
        if (cv) {
            CGFloat pageWidth = cv.bounds.size.width;
            if (pageWidth > 0) {
                NSInteger cvIdx = (NSInteger)round(cv.contentOffset.x / pageWidth);
                if (cvIdx > currentIdx)
                    currentIdx = cvIdx;
            }
        }
    }

    if (currentIdx < 0)
        return 0;
    if ((NSUInteger)currentIdx >= children.count)
        return (NSInteger)children.count - 1;

    return currentIdx;
}

// MARK: - Media resolution (deterministic, with BFS fallback)

/// Walk UP the superview chain to find the cell that actually CONTAINS this UFI/button.
/// This is the cell the button belongs to — independent of which cell is currently
/// centered, so it doesn't drift with scroll timing.
static UICollectionViewCell *MGReelsOwnEnclosingCell(UIView *view) {
    Class carouselClass = NSClassFromString(@"IGSundialViewerCarouselCell");
    Class videoCellClass = NSClassFromString(@"IGSundialViewerVideoCell");
    Class photoCellClass = NSClassFromString(@"IGSundialViewerPhotoCell");
    UIView *current = view;
    for (NSInteger depth = 0; current && depth < 25; depth++) {
        if ((carouselClass && [current isKindOfClass:carouselClass]) ||
            (videoCellClass && [current isKindOfClass:videoCellClass]) ||
            (photoCellClass && [current isKindOfClass:photoCellClass])) {
            return (UICollectionViewCell *)current;
        }
        current = current.superview;
    }
    return nil;
}

/// Primary resolution: the UFI's OWN enclosing cell (per-button correct, timing-independent).
/// Fallback: globally-centered cell via the paging collection view, then the delegate chain.
static id MGReelsMediaProvider(UIView *sourceView) {
    // --- PRIMARY: resolve THIS UFI's own enclosing cell ---
    UICollectionViewCell *ownCell = MGReelsOwnEnclosingCell(sourceView);
    if (ownCell) {
        id media = MGReelsMediaFromCell(ownCell);
        if (media) {
            return media; // carousel parent returned as-is; currentIndexResolver picks the child
        }
    }

    // --- FALLBACK: globally-centered cell via IGUnifiedVideoCollectionView ---
    UICollectionView *pagingView = MGReelsFindPagingCollectionView(sourceView);
    if (pagingView) {
        UICollectionViewCell *currentCell = MGReelsCurrentCellFromPagingView(pagingView);
        if (currentCell) {
            id media = MGReelsMediaFromCell(currentCell);
            if (media) {
                return media;
            }
        }
    }

    // Last resort: delegate chain
    id delegate = MGObjectForSelector(sourceView, @"delegate");
    id media = MGObjectForSelector(delegate, @"media");
    if (!media)
        media = MGKVCObject(delegate, @"media");
    return media;
}

static id MGReelsBulkMediaProvider(UIView *sourceView) {
    UICollectionViewCell *ownCell = MGReelsOwnEnclosingCell(sourceView);
    if (ownCell) {
        id media = MGReelsMediaFromCell(ownCell);
        Class carouselClass = NSClassFromString(@"IGSundialViewerCarouselCell");
        if (media && carouselClass && [ownCell isKindOfClass:carouselClass]) {
            NSArray *children = MGReelsCarouselChildren(media);
            if (children.count > 1)
                return media;
        }
    }
    return MGReelsMediaProvider(sourceView);
}

// MARK: - Current index resolution

static NSInteger MGReelsCurrentIndexFromVerticalUFI(UIView *verticalUFIView) {
    if (!verticalUFIView)
        return -1;

    for (NSString *selectorName in @[ @"pageIndicator", @"pagingControl" ]) {
        id indicator = MGObjectForSelector(verticalUFIView, selectorName);
        if ([indicator isKindOfClass:[UIPageControl class]])
            return (NSInteger)((UIPageControl *)indicator).currentPage;
        NSNumber *currentPageNumber = [MGUtils numericValueForObj:indicator selectorName:@"currentPage"];
        if (currentPageNumber)
            return currentPageNumber.integerValue;
    }

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:verticalUFIView];
    while (queue.count > 0) {
        UIView *candidate = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([candidate isKindOfClass:[UIPageControl class]])
            return (NSInteger)((UIPageControl *)candidate).currentPage;
        for (UIView *subview in candidate.subviews)
            [queue addObject:subview];
    }

    return -1;
}

static NSInteger MGReelsCurrentIndexForContext(UIView *sourceView) {
    // PRIMARY: this UFI's own enclosing carousel cell.
    UICollectionViewCell *ownCell = MGReelsOwnEnclosingCell(sourceView);
    if (ownCell) {
        id parentMedia = MGReelsMediaFromCell(ownCell);
        Class carouselClass = NSClassFromString(@"IGSundialViewerCarouselCell");
        if (carouselClass && [ownCell isKindOfClass:carouselClass] && parentMedia) {
            NSInteger carouselIndex = MGReelsCarouselCurrentIndex(ownCell, parentMedia);
            if (carouselIndex >= 0)
                return carouselIndex;
        }
    }

    // Fallback: UFI page indicator
    NSInteger ufiIndex = MGReelsCurrentIndexFromVerticalUFI(sourceView);
    return ufiIndex >= 0 ? ufiIndex : 0;
}

// MARK: - Caption & repost

static NSString *MGReelsCaptionForContext(MGActionButtonContext *context, id media, NSArray *entries, NSInteger currentIndex) {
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

static BOOL MGReelsTriggerRepost(MGActionButtonContext *context) {
    if (!context.view)
        return NO;

    // IG 436+ renamed these to drop the leading underscore (`didTapRepostButton`);
    // older versions used `_didTapRepostButton` / `_didTapRepostButton:`. Try every
    // known variant so the action button's repost works across versions.
    NSArray<NSString *> *noArgSelectors = @[ @"didTapRepostButton", @"_didTapRepostButton" ];
    for (NSString *selectorName in noArgSelectors) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([context.view respondsToSelector:selector]) {
            ((void (*)(id, SEL))objc_msgSend)(context.view, selector);
            return YES;
        }
    }

    NSArray<NSString *> *oneArgSelectors = @[ @"didTapRepostButton:", @"_didTapRepostButton:" ];
    for (NSString *selectorName in oneArgSelectors) {
        SEL selector = NSSelectorFromString(selectorName);
        if ([context.view respondsToSelector:selector]) {
            ((void (*)(id, SEL, id))objc_msgSend)(context.view, selector, nil);
            return YES;
        }
    }

    return NO;
}

// MARK: - Action context

static MGActionButtonContext *MGReelsActionContext(UIView *verticalUFIView) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceReels;
    context.view = verticalUFIView;
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceReels);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceReels);
    context.mediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGReelsMediaProvider(resolvedContext.view);
    };
    context.bulkMediaResolver = ^id(MGActionButtonContext *resolvedContext) {
        return MGReelsBulkMediaProvider(resolvedContext.view);
    };
    context.currentIndexResolver = ^NSInteger(MGActionButtonContext *resolvedContext) {
        return MGReelsCurrentIndexForContext(resolvedContext.view);
    };
    context.captionResolver = ^NSString *(MGActionButtonContext *resolvedContext, id media, NSArray *entries, NSInteger currentIndex) {
        return MGReelsCaptionForContext(resolvedContext, media, entries, currentIndex);
    };
    context.repostHandler = ^BOOL(MGActionButtonContext *resolvedContext) {
        return MGReelsTriggerRepost(resolvedContext);
    };
    return context;
}

// MARK: - Layout check

static BOOL MGReelsConstraintMatches(NSLayoutConstraint *constraint, CGFloat constant) {
    return constraint && constraint.active && ABS(constraint.constant - constant) < 0.5;
}

static BOOL MGReelsActionButtonLayoutIsCurrent(UIButton *button) {
    if (![button isKindOfClass:[UIButton class]] || button.hidden || !button.superview)
        return NO;

    NSLayoutConstraint *bottomConstraint = objc_getAssociatedObject(button, kMGReelsActionBottomConstraintAssocKey);
    NSLayoutConstraint *centerXConstraint = objc_getAssociatedObject(button, kMGReelsActionCenterXConstraintAssocKey);
    NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(button, kMGReelsActionWidthConstraintAssocKey);
    NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(button, kMGReelsActionHeightConstraintAssocKey);

    return MGReelsConstraintMatches(bottomConstraint, kMGReelsActionButtonBottomOffset) &&
           centerXConstraint && centerXConstraint.active &&
           MGReelsConstraintMatches(widthConstraint, kMGReelsActionButtonSize) &&
           MGReelsConstraintMatches(heightConstraint, kMGReelsActionButtonSize);
}

// MARK: - Installer (with media-change gate — Layer 1)

void MGInstallReelsActionButton(UIView *verticalUFIView) {
    if (!verticalUFIView)
        return;

    UIButton *button = (UIButton *)[verticalUFIView viewWithTag:kMGReelsActionButtonTag];
    if (![MGUtils getBoolPref:@"reels_action_btn"]) {
        [button removeFromSuperview];
        return;
    }

    // This must run before the layout/media early return: HDR/EDR changes can
    // update Instagram's like tint without changing the reel or our constraints.
    if (button)
        MGApplyReelsNativeUFIColor(button, MGReelsNativeUFIColor(verticalUFIView));

    // Resolve current media to detect whether we need to reconfigure
    id currentMedia = MGReelsMediaProvider(verticalUFIView);
    NSInteger currentCarouselIdx = MGReelsCurrentIndexForContext(verticalUFIView);
    id lastMedia = button ? objc_getAssociatedObject(button, kMGReelsActionButtonMediaKey) : nil;
    NSNumber *lastCarouselIdx = button ? objc_getAssociatedObject(button, kMGReelsActionButtonCarouselIndexKey) : nil;

    BOOL mediaChanged = (lastMedia != currentMedia) ||
                        (lastCarouselIdx && lastCarouselIdx.integerValue != currentCarouselIdx);

    if (MGReelsActionButtonLayoutIsCurrent(button) && !mediaChanged) {
        return;
    }

    button = MGActionButtonWithTag(verticalUFIView, kMGReelsActionButtonTag);
    MGConfigureActionButton(button, MGReelsActionContext(verticalUFIView));

    // Store the resolved media + carousel index for change detection on next call
    objc_setAssociatedObject(button, kMGReelsActionButtonMediaKey, currentMedia, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, kMGReelsActionButtonCarouselIndexKey, @(currentCarouselIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (button.hidden)
        return;

    button.translatesAutoresizingMaskIntoConstraints = NO;

    NSLayoutConstraint *bottomConstraint = objc_getAssociatedObject(button, kMGReelsActionBottomConstraintAssocKey);
    NSLayoutConstraint *centerXConstraint = objc_getAssociatedObject(button, kMGReelsActionCenterXConstraintAssocKey);
    NSLayoutConstraint *widthConstraint = objc_getAssociatedObject(button, kMGReelsActionWidthConstraintAssocKey);
    NSLayoutConstraint *heightConstraint = objc_getAssociatedObject(button, kMGReelsActionHeightConstraintAssocKey);

    if (!bottomConstraint || !centerXConstraint || !widthConstraint || !heightConstraint) {
        bottomConstraint = [button.bottomAnchor constraintEqualToAnchor:verticalUFIView.topAnchor constant:kMGReelsActionButtonBottomOffset];
        centerXConstraint = [button.centerXAnchor constraintEqualToAnchor:verticalUFIView.centerXAnchor];
        widthConstraint = [button.widthAnchor constraintEqualToConstant:kMGReelsActionButtonSize];
        heightConstraint = [button.heightAnchor constraintEqualToConstant:kMGReelsActionButtonSize];
        [NSLayoutConstraint activateConstraints:@[ bottomConstraint, centerXConstraint, widthConstraint, heightConstraint ]];

        objc_setAssociatedObject(button, kMGReelsActionBottomConstraintAssocKey, bottomConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGReelsActionCenterXConstraintAssocKey, centerXConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGReelsActionWidthConstraintAssocKey, widthConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(button, kMGReelsActionHeightConstraintAssocKey, heightConstraint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    bottomConstraint.constant = kMGReelsActionButtonBottomOffset;
    widthConstraint.constant = kMGReelsActionButtonSize;
    heightConstraint.constant = kMGReelsActionButtonSize;

    verticalUFIView.clipsToBounds = NO;
    verticalUFIView.layer.masksToBounds = NO;
    [verticalUFIView bringSubviewToFront:button];
    MGApplyButtonStyle(button, MGActionButtonSourceReels);
    MGApplyReelsNativeUFIColor(button, MGReelsNativeUFIColor(verticalUFIView));
}

%group MGReelsActionButtonHooks

%hook IGSundialViewerVerticalUFI
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ReelsActionButton.layoutSubviews");
    MGInstallReelsActionButton((UIView *)self);
}
%end

%end

extern "C" void MGInstallReelsActionButtonHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"reels_action_btn"])
        return;

    // IG 436+ renamed the Reels UFI class to a Swift-mangled symbol; resolve it at
    // runtime and bind the hook group to it. Bail (without burning the once token)
    // if the class isn't registered yet so a later pass can retry.
    Class ufiClass = MGReelsVerticalUFIClass();
    if (!ufiClass)
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGReelsActionButtonHooks, IGSundialViewerVerticalUFI = ufiClass);
    });
}
