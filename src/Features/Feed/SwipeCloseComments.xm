#import "../../Utils.h"

#import <objc/message.h>
#import <objc/runtime.h>

static char kMGSwipeCloseCommentsInstalledKey;
static char kMGSwipeCloseCommentsTargetKey;

static NSString *const kMGSwipeCloseCommentsDirectionKey = @"general_comments_swipe_close_direction";
static NSString *const kMGSwipeCloseCommentsDirectionLeft = @"left";
static NSString *const kMGSwipeCloseCommentsDirectionRight = @"right";
static NSString *const kMGSwipeCloseCommentsDirectionBoth = @"both";

typedef NS_OPTIONS(NSUInteger, MGSwipeCloseCommentsDirection) {
    MGSwipeCloseCommentsDirectionLeft = 1 << 0,
    MGSwipeCloseCommentsDirectionRight = 1 << 1,
};

static CGFloat const kMGCommentsSwipeMinimumHorizontalDistance = 8.0;
static CGFloat const kMGCommentsSwipeCommitProgress = 0.3;
static CGFloat const kMGCommentsSwipeVelocityCommitMinimumDistance = 70.0;
static CGFloat const kMGCommentsSwipeCommitVelocity = 800.0;

static MGSwipeCloseCommentsDirection MGSwipeCloseCommentsDirectionFromPref(void) {
    NSString *value = [MGUtils getStringPref:kMGSwipeCloseCommentsDirectionKey];
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionLeft]) {
        return MGSwipeCloseCommentsDirectionLeft;
    }
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionRight]) {
        return MGSwipeCloseCommentsDirectionRight;
    }
    if ([value isEqualToString:kMGSwipeCloseCommentsDirectionBoth]) {
        return MGSwipeCloseCommentsDirectionLeft | MGSwipeCloseCommentsDirectionRight;
    }
    return MGSwipeCloseCommentsDirectionLeft | MGSwipeCloseCommentsDirectionRight;
}

static NSString *MGCommentsSwipeDescribe(id object) {
    if (!object)
        return @"nil";
    return [NSString stringWithFormat:@"%@<%p>", NSStringFromClass([object class]), object];
}

static NSString *MGCommentsSwipeStateName(UIGestureRecognizerState state) {
    switch (state) {
    case UIGestureRecognizerStatePossible:
        return @"possible";
    case UIGestureRecognizerStateBegan:
        return @"began";
    case UIGestureRecognizerStateChanged:
        return @"changed";
    case UIGestureRecognizerStateEnded:
        return @"ended";
    case UIGestureRecognizerStateCancelled:
        return @"cancelled";
    case UIGestureRecognizerStateFailed:
        return @"failed";
    default:
        return [NSString stringWithFormat:@"unknown(%ld)", (long)state];
    }
}

static CGFloat MGCommentsSwipeSignedHorizontalProgress(CGFloat translationX, MGSwipeCloseCommentsDirection direction) {
    if ((direction & MGSwipeCloseCommentsDirectionLeft) && translationX < 0.0) {
        return -translationX;
    }
    if ((direction & MGSwipeCloseCommentsDirectionRight) && translationX > 0.0) {
        return translationX;
    }
    return 0.0;
}

static CGFloat MGCommentsSwipeSignedHorizontalVelocity(CGFloat velocityX, MGSwipeCloseCommentsDirection direction) {
    if ((direction & MGSwipeCloseCommentsDirectionLeft) && velocityX < 0.0) {
        return -velocityX;
    }
    if ((direction & MGSwipeCloseCommentsDirectionRight) && velocityX > 0.0) {
        return velocityX;
    }
    return 0.0;
}

static NSNumber *MGCommentsSwipeNumberFromSelector(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector])
        return nil;
    @try {
        double (*sendDouble)(id, SEL) = (double (*)(id, SEL))objc_msgSend;
        return @(sendDouble(object, selector));
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSNumber *MGCommentsSwipeUnsignedNumberFromSelector(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector])
        return nil;
    @try {
        unsigned long long (*sendUnsigned)(id, SEL) = (unsigned long long (*)(id, SEL))objc_msgSend;
        return @(sendUnsigned(object, selector));
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSNumber *MGCommentsSwipeBoolNumberFromSelector(id object, SEL selector) {
    if (!object || ![object respondsToSelector:selector])
        return nil;
    @try {
        BOOL (*sendBool)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
        return @(sendBool(object, selector));
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL MGCommentsSwipeStringLooksCommentRelated(NSString *value) {
    return [value rangeOfString:@"comment" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL MGCommentsSwipeStringLooksShareRelated(NSString *value) {
    if (value.length == 0)
        return NO;
    NSArray<NSString *> *patterns = @[
        @"share",
        @"IGExternalShare",
        @"ShareSheet",
        @"Copy link",
        @"WhatsApp",
        @"Add to story"
    ];
    for (NSString *pattern in patterns) {
        if ([value rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static BOOL MGCommentsSwipeViewTreeLooksShareRelated(UIView *view, NSUInteger depth, NSUInteger *visitedCount, NSString **reason) {
    if (!view || depth > 8 || *visitedCount > 180) {
        return NO;
    }
    *visitedCount += 1;

    NSString *className = NSStringFromClass([view class]);
    if (MGCommentsSwipeStringLooksShareRelated(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view class %@", className];
        return YES;
    }

    NSString *identifier = view.accessibilityIdentifier;
    if (MGCommentsSwipeStringLooksShareRelated(identifier)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityIdentifier %@", identifier];
        return YES;
    }

    NSString *label = view.accessibilityLabel;
    if (MGCommentsSwipeStringLooksShareRelated(label)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityLabel %@", label];
        return YES;
    }

    UIResponder *responder = view.nextResponder;
    if (responder && MGCommentsSwipeStringLooksShareRelated(NSStringFromClass([responder class]))) {
        if (reason)
            *reason = [NSString stringWithFormat:@"nextResponder %@", NSStringFromClass([responder class])];
        return YES;
    }

    for (UIView *subview in view.subviews) {
        if (MGCommentsSwipeViewTreeLooksShareRelated(subview, depth + 1, visitedCount, reason)) {
            return YES;
        }
    }

    return NO;
}

static BOOL MGCommentsSwipeControllerTreeLooksShareRelated(UIViewController *controller, NSUInteger depth, NSString **reason) {
    if (!controller || depth > 5) {
        return NO;
    }

    NSString *className = NSStringFromClass([controller class]);
    if (MGCommentsSwipeStringLooksShareRelated(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller class %@", className];
        return YES;
    }

    NSString *title = controller.title;
    if (MGCommentsSwipeStringLooksShareRelated(title)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller title %@", title];
        return YES;
    }

    for (UIViewController *child in controller.childViewControllers) {
        if (MGCommentsSwipeControllerTreeLooksShareRelated(child, depth + 1, reason)) {
            return YES;
        }
    }

    UIViewController *presented = controller.presentedViewController;
    if (presented && presented != controller) {
        if (MGCommentsSwipeControllerTreeLooksShareRelated(presented, depth + 1, reason)) {
            return YES;
        }
    }

    return NO;
}

static BOOL MGCommentsSwipeViewTreeLooksCommentRelated(UIView *view, NSUInteger depth, NSUInteger *visitedCount, NSString **reason) {
    if (!view || depth > 8 || *visitedCount > 180) {
        return NO;
    }
    *visitedCount += 1;

    NSString *className = NSStringFromClass([view class]);
    if (MGCommentsSwipeStringLooksCommentRelated(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view class %@", className];
        return YES;
    }

    NSString *identifier = view.accessibilityIdentifier;
    if (MGCommentsSwipeStringLooksCommentRelated(identifier)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityIdentifier %@", identifier];
        return YES;
    }

    NSString *label = view.accessibilityLabel;
    if (MGCommentsSwipeStringLooksCommentRelated(label)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"view accessibilityLabel %@", label];
        return YES;
    }

    UIResponder *responder = view.nextResponder;
    if (responder && MGCommentsSwipeStringLooksCommentRelated(NSStringFromClass([responder class]))) {
        if (reason)
            *reason = [NSString stringWithFormat:@"nextResponder %@", NSStringFromClass([responder class])];
        return YES;
    }

    for (UIView *subview in view.subviews) {
        if (MGCommentsSwipeViewTreeLooksCommentRelated(subview, depth + 1, visitedCount, reason)) {
            return YES;
        }
    }

    return NO;
}

static BOOL MGCommentsSwipeControllerTreeLooksCommentRelated(UIViewController *controller, NSUInteger depth, NSString **reason) {
    if (!controller || depth > 5) {
        return NO;
    }

    NSString *className = NSStringFromClass([controller class]);
    if (MGCommentsSwipeStringLooksCommentRelated(className)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller class %@", className];
        return YES;
    }

    NSString *title = controller.title;
    if (MGCommentsSwipeStringLooksCommentRelated(title)) {
        if (reason)
            *reason = [NSString stringWithFormat:@"controller title %@", title];
        return YES;
    }

    for (UIViewController *child in controller.childViewControllers) {
        if (MGCommentsSwipeControllerTreeLooksCommentRelated(child, depth + 1, reason)) {
            return YES;
        }
    }

    UIViewController *presented = controller.presentedViewController;
    if (presented && presented != controller) {
        if (MGCommentsSwipeControllerTreeLooksCommentRelated(presented, depth + 1, reason)) {
            return YES;
        }
    }

    return NO;
}

static UIView *MGCommentsSwipeContentView(UIViewController *controller) {
    UIView *root = controller.view;
    if ([root.accessibilityIdentifier isEqualToString:@"ig-partial-modal-sheet-view-controller-content"]) {
        return root;
    }

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:root ?: [UIView new]];
    NSUInteger index = 0;
    while (index < queue.count && index < 160) {
        UIView *view = queue[index++];
        if ([view.accessibilityIdentifier isEqualToString:@"ig-partial-modal-sheet-view-controller-content"]) {
            return view;
        }
        [queue addObjectsFromArray:view.subviews];
    }
    return root;
}

static UIView *MGCommentsSwipeSheetContainerView(UIViewController *controller, UIView *contentView) {
    if (!controller)
        return contentView;

    UIView *root = controller.view;
    CGRect rootWindowFrame = root ? [root convertRect:root.bounds toView:nil] : CGRectZero;
    CGFloat screenHeight = CGRectGetHeight([UIScreen mainScreen].bounds);
    if (screenHeight < 1.0)
        screenHeight = CGRectGetHeight(rootWindowFrame);

    UIView *bestView = nil;
    UIView *view = contentView;
    while (view && view != root) {
        CGRect windowFrame = [view convertRect:view.bounds toView:nil];
        BOOL hasUsefulSize = CGRectGetHeight(windowFrame) > 80.0 && CGRectGetWidth(windowFrame) > 80.0;
        BOOL notFullScreenWrapper = CGRectGetMinY(windowFrame) > 8.0 || CGRectGetHeight(windowFrame) < screenHeight * 0.94;
        if (hasUsefulSize && notFullScreenWrapper) {
            bestView = view;
            break;
        }
        view = view.superview;
    }

    if (bestView) {
        return bestView;
    }

    view = contentView;
    while (view.superview && view.superview != root) {
        view = view.superview;
    }
    return contentView ?: view ?
                               : root;
}

static CGFloat MGCommentsSwipeDismissDistanceForView(UIViewController *controller, UIView *sheetView) {
    CGRect rootFrame = [controller.view convertRect:controller.view.bounds toView:nil];
    CGRect sheetFrame = [sheetView convertRect:sheetView.bounds toView:nil];
    CGFloat screenHeight = CGRectGetHeight(rootFrame);
    if (screenHeight < 1.0) {
        screenHeight = CGRectGetHeight([UIScreen mainScreen].bounds);
    }

    CGFloat distanceToMoveTopBelowScreen = screenHeight - CGRectGetMinY(sheetFrame) + 36.0;
    return MAX(distanceToMoveTopBelowScreen, 180.0);
}

@interface MGSwipeCloseCommentsTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIViewController *controller;
@property (nonatomic) MGSwipeCloseCommentsDirection direction;
@property (nonatomic) BOOL hasLoggedSheetState;
@property (nonatomic, weak) UIView *activeSheetView;
@property (nonatomic) CGAffineTransform originalTransform;
@property (nonatomic) CGFloat activeDismissDistance;
@end

@implementation MGSwipeCloseCommentsTarget

- (void)logSheetStateIfNeededForController:(UIViewController *)controller contentView:(UIView *)contentView {
    if (self.hasLoggedSheetState) {
        return;
    }
    self.hasLoggedSheetState = YES;

    MGLog(@"General", @"[MartyGram CommentsSwipe] Sheet state controller=%@ content=%@ target=%@ sheetOffset=%@ disablePanToClose=%@ disableVerticalPan=%@ shouldSuppressDismiss=%@",
           MGCommentsSwipeDescribe(controller),
           MGCommentsSwipeDescribe(contentView),
           MGCommentsSwipeUnsignedNumberFromSelector(controller, @selector(targetSheetState)) ?: @"n/a",
           MGCommentsSwipeNumberFromSelector(controller, @selector(sheetOffset)) ?: @"n/a",
           MGCommentsSwipeBoolNumberFromSelector(controller, @selector(disablePanToClose)) ?: @"n/a",
           MGCommentsSwipeBoolNumberFromSelector(controller, @selector(disableVerticalPan)) ?: @"n/a",
           MGCommentsSwipeBoolNumberFromSelector(controller, @selector(shouldSuppressDismiss)) ?: @"n/a");
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    UIView *contentView = gesture.view;
    UIViewController *controller = self.controller ?: [MGUtils viewControllerForView:contentView];
    CGPoint translation = [gesture translationInView:contentView];
    CGPoint velocity = [gesture velocityInView:contentView];

    CGFloat verticalTranslation = MGCommentsSwipeSignedHorizontalProgress(translation.x, self.direction);
    CGFloat verticalVelocity = MGCommentsSwipeSignedHorizontalVelocity(velocity.x, self.direction);

    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.hasLoggedSheetState = NO;
        [self logSheetStateIfNeededForController:controller contentView:contentView];
        self.activeSheetView = MGCommentsSwipeSheetContainerView(controller, contentView);
        self.originalTransform = self.activeSheetView.transform;
        self.activeDismissDistance = MGCommentsSwipeDismissDistanceForView(controller, self.activeSheetView);
        CGRect sheetWindowFrame = [self.activeSheetView convertRect:self.activeSheetView.bounds toView:nil];
        CGRect contentWindowFrame = [contentView convertRect:contentView.bounds toView:nil];
        CGRect rootWindowFrame = [controller.view convertRect:controller.view.bounds toView:nil];
        MGLog(@"General", @"[MartyGram CommentsSwipe] Interactive begin sheet=%@ sheetFrame=%@ contentFrame=%@ rootFrame=%@ dismissDistance=%.1f originalTransform=%@",
               MGCommentsSwipeDescribe(self.activeSheetView),
               NSStringFromCGRect(sheetWindowFrame),
               NSStringFromCGRect(contentWindowFrame),
               NSStringFromCGRect(rootWindowFrame),
               self.activeDismissDistance,
               NSStringFromCGAffineTransform(self.originalTransform));
    }

    UIView *sheetView = self.activeSheetView ?: MGCommentsSwipeSheetContainerView(controller, contentView);
    CGFloat clampedTranslation = MAX(0.0, MIN(verticalTranslation, self.activeDismissDistance));
    CGFloat progress = self.activeDismissDistance > 1.0 ? clampedTranslation / self.activeDismissDistance : 0.0;

    BOOL shouldLog = gesture.state == UIGestureRecognizerStateBegan ||
                     gesture.state == UIGestureRecognizerStateEnded ||
                     gesture.state == UIGestureRecognizerStateCancelled ||
                     gesture.state == UIGestureRecognizerStateFailed;
    if (shouldLog) {
        MGLog(@"General", @"[MartyGram CommentsSwipe] Interactive pan state=%@ rawX=%.1f rawVX=%.1f mappedY=%.1f mappedVY=%.1f progress=%.2f controller=%@ sheet=%@",
               MGCommentsSwipeStateName(gesture.state),
               translation.x,
               velocity.x,
               clampedTranslation,
               verticalVelocity,
               progress,
               MGCommentsSwipeDescribe(controller),
               MGCommentsSwipeDescribe(sheetView));
    }

    BOOL finished = gesture.state == UIGestureRecognizerStateEnded ||
                    gesture.state == UIGestureRecognizerStateCancelled ||
                    gesture.state == UIGestureRecognizerStateFailed;
    if (!finished) {
        sheetView.transform = CGAffineTransformTranslate(self.originalTransform, 0.0, clampedTranslation);
        return;
    }

    BOOL distanceCommitted = progress >= kMGCommentsSwipeCommitProgress;
    BOOL velocityCommitted = clampedTranslation >= kMGCommentsSwipeVelocityCommitMinimumDistance && verticalVelocity >= kMGCommentsSwipeCommitVelocity;
    BOOL committed = gesture.state == UIGestureRecognizerStateEnded && (distanceCommitted || velocityCommitted);
    if (!committed) {
        [UIView animateWithDuration:0.24
                              delay:0.0
                            options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
                             sheetView.transform = self.originalTransform;
                         }
                         completion:nil];
        MGLog(@"General", @"[MartyGram CommentsSwipe] Interactive cancel progress=%.2f translationY=%.1f velocityY=%.1f distanceCommitted=%d velocityCommitted=%d",
               progress,
               clampedTranslation,
               verticalVelocity,
               distanceCommitted,
               velocityCommitted);
        return;
    }

    MGLog(@"General", @"[MartyGram CommentsSwipe] Interactive commit progress=%.2f translationY=%.1f velocityY=%.1f distanceCommitted=%d velocityCommitted=%d usingNativeDismiss=1",
           progress,
           clampedTranslation,
           verticalVelocity,
           distanceCommitted,
           velocityCommitted);

    sheetView.userInteractionEnabled = NO;
    [controller dismissViewControllerAnimated:YES
                                   completion:^{
                                       sheetView.userInteractionEnabled = YES;
                                       sheetView.transform = self.originalTransform;
                                   }];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    (void)gestureRecognizer;
    UIView *view = touch.view;
    while (view) {
        if ([view isKindOfClass:[UIControl class]]) {
            return NO;
        }
        view = view.superview;
    }
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        return YES;
    }

    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    CGPoint translation = [pan translationInView:pan.view];
    CGPoint velocity = [pan velocityInView:pan.view];
    CGFloat allowedProgress = MGCommentsSwipeSignedHorizontalProgress(translation.x, self.direction);
    CGFloat allowedVelocity = MGCommentsSwipeSignedHorizontalVelocity(velocity.x, self.direction);
    BOOL horizontalEnough = fabs(velocity.x) > fabs(velocity.y) * 1.15 || fabs(translation.x) > fabs(translation.y) * 1.15;
    BOOL shouldBegin = horizontalEnough && (allowedProgress >= kMGCommentsSwipeMinimumHorizontalDistance || allowedVelocity > 160.0);

    MGLog(@"General", @"[MartyGram CommentsSwipe] Pan shouldBegin=%d translation=(%.1f, %.1f) velocity=(%.1f, %.1f) allowedProgress=%.1f allowedVelocity=%.1f direction=%lu",
           shouldBegin,
           translation.x,
           translation.y,
           velocity.x,
           velocity.y,
           allowedProgress,
           allowedVelocity,
           (unsigned long)self.direction);
    return shouldBegin;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return YES;
}

@end

static void MGInstallSwipeCloseCommentsGesture(UIViewController *controller) {
    if (![MGUtils getBoolPref:@"general_comments_swipe_close"]) {
        return;
    }

    UIView *contentView = MGCommentsSwipeContentView(controller);
    if (!contentView) {
        MGWarnLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@: content view not found", MGCommentsSwipeDescribe(controller));
        return;
    }

    if ([objc_getAssociatedObject(contentView, &kMGSwipeCloseCommentsInstalledKey) boolValue]) {
        return;
    }

    NSString *excludedReason = nil;
    NSUInteger excludedVisitedCount = 0;
    if (MGCommentsSwipeControllerTreeLooksShareRelated(controller, 0, &excludedReason) ||
        MGCommentsSwipeViewTreeLooksShareRelated(contentView, 0, &excludedVisitedCount, &excludedReason)) {
        MGLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@ content=%@: share-sheet surface detected reason=%@ visited=%lu",
               MGCommentsSwipeDescribe(controller),
               MGCommentsSwipeDescribe(contentView),
               excludedReason ?: @"unknown",
               (unsigned long)excludedVisitedCount);
        return;
    }

    NSString *reason = nil;
    if (!MGCommentsSwipeControllerTreeLooksCommentRelated(controller, 0, &reason)) {
        NSUInteger visitedCount = 0;
        if (!MGCommentsSwipeViewTreeLooksCommentRelated(contentView, 0, &visitedCount, &reason)) {
            MGLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@ content=%@: no comment-related controller/view found, visited=%lu",
                   MGCommentsSwipeDescribe(controller),
                   MGCommentsSwipeDescribe(contentView),
                   (unsigned long)visitedCount);
            return;
        }
    }

    MGSwipeCloseCommentsTarget *target = [[MGSwipeCloseCommentsTarget alloc] init];
    target.controller = controller;
    target.direction = MGSwipeCloseCommentsDirectionFromPref();

    if (target.direction == 0) {
        MGWarnLog(@"General", @"[MartyGram CommentsSwipe] Skipping %@: no swipe directions enabled", MGCommentsSwipeDescribe(controller));
        return;
    }

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:target action:@selector(handlePan:)];
    pan.delegate = target;
    pan.cancelsTouchesInView = NO;
    [contentView addGestureRecognizer:pan];

    objc_setAssociatedObject(contentView, &kMGSwipeCloseCommentsTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(contentView, &kMGSwipeCloseCommentsInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    MGLog(@"General", @"[MartyGram CommentsSwipe] Installed horizontal pan recognizer on content=%@ controller=%@ directionPref=%@ directionMask=%lu reason=%@ existingGestures=%lu",
           MGCommentsSwipeDescribe(contentView),
           MGCommentsSwipeDescribe(controller),
           [MGUtils getStringPref:kMGSwipeCloseCommentsDirectionKey] ?: @"both",
           (unsigned long)target.direction,
           reason ?: @"unknown",
           (unsigned long)contentView.gestureRecognizers.count);
}

%group MGSwipeCloseCommentsHooks

%hook IGDSDefaultPartialModalSheetViewController

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGInstallSwipeCloseCommentsGesture((UIViewController *)self);

    __weak UIViewController *weakController = (UIViewController *)self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *controller = weakController;
        if (controller) {
            MGInstallSwipeCloseCommentsGesture(controller);
        }
    });
}

%end

%end

extern "C" void MGInstallSwipeCloseCommentsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"general_comments_swipe_close"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGLog(@"General", @"[MartyGram CommentsSwipe] Installing hooks");
        %init(MGSwipeCloseCommentsHooks);
    });
}
