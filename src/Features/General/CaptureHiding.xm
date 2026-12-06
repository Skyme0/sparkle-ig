#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "../../Shared/UI/MGChrome.h"
#import "../../Utils.h"
#import "CaptureHiding.h"
#import "../../App/MGPerfMeter.h"

static const void *kMGCaptureFieldKey = &kMGCaptureFieldKey;
static const void *kMGCaptureCanvasKey = &kMGCaptureCanvasKey;

const NSInteger kMGCaptureFollowIndicatorTag = 926003;

// All capture tags fall within [921341, 926003]. A fast integer range check lets
// the vast majority of views (tag == 0) exit without boxing an NSNumber or
// touching the NSSet.
#define MG_CAPTURE_TAG_MIN 921341
#define MG_CAPTURE_TAG_MAX 926003

static inline BOOL MGCaptureTagMayMatch(NSInteger tag) {
    return tag >= MG_CAPTURE_TAG_MIN && tag <= MG_CAPTURE_TAG_MAX;
}

static NSSet<NSNumber *> *MGCaptureHiddenTags(void) {
    static NSSet<NSNumber *> *tags;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        tags = [NSSet setWithArray:@[
            @921341, @921342, @921343, @921344, @921345,
            @921399, @921400,
            @926001, @926002,
            @(kMGCaptureFollowIndicatorTag)
        ]];
    });
    return tags;
}

static inline Class MGChromeButtonClass(void) {
    static Class cls;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cls = NSClassFromString(@"MGChromeButton");
    });
    return cls;
}

static UIView *MGFindCanvasView(UIView *root, int depth) {
    if (!root || depth > 4)
        return nil;
    for (UIView *sub in root.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"CanvasView"] ||
            [cls containsString:@"TextLayoutCanvas"]) {
            return sub;
        }
        UIView *found = MGFindCanvasView(sub, depth + 1);
        if (found)
            return found;
    }
    return nil;
}

static NSString *MGCaptureSubviewSummary(UIView *view) {
    if (!view)
        return @"(nil)";

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (UIView *subview in view.subviews) {
        [parts addObject:[NSString stringWithFormat:@"%@<%p> tag=%ld hidden=%@ alpha=%.2f",
                                                    NSStringFromClass(subview.class),
                                                    subview,
                                                    (long)subview.tag,
                                                    subview.hidden ? @"YES" : @"NO",
                                                    subview.alpha]];
    }
    return parts.count ? [parts componentsJoinedByString:@", "] : @"(none)";
}

static void MGEnsureSecureCanvas(UIView *button) {
    if (!button || !button.window)
        return;
    if ([button isKindOfClass:NSClassFromString(@"MGChromeButton")])
        return;
    if (![MGUtils getBoolPref:@"interface_hide_ui_on_capture"])
        return;

    // Check if secure field already exists
    UITextField *field = objc_getAssociatedObject(button, kMGCaptureFieldKey);
    if (field)
        return;

    MGLog(@"Capture", @"Creating secure canvas for tag=%ld class=%@",
           (long)button.tag, NSStringFromClass([button class]));

    // 1. Create secure text field
    field = [UITextField new];
    // Marked before it turns secure: the Instants screenshot bypass would
    // otherwise switch it off, and the eye and action buttons in the Instants
    // viewer would show in screenshots.
    MGChromeMarkSecureFieldOwned(field);
    field.secureTextEntry = YES;
    field.userInteractionEnabled = NO;
    field.backgroundColor = [UIColor clearColor];
    field.borderStyle = UITextBorderStyleNone;
    field.textColor = [UIColor clearColor];
    field.tintColor = [UIColor clearColor];
    field.translatesAutoresizingMaskIntoConstraints = NO;

    // Associate it BEFORE adding as subview so the addSubview: hook recognizes it
    objc_setAssociatedObject(button, kMGCaptureFieldKey, field, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // 2. Snapshot existing children (if any were added before didMoveToWindow)
    NSMutableArray<UIView *> *existing = [NSMutableArray array];
    for (UIView *child in button.subviews) {
        if (child != field) {
            [existing addObject:child];
        }
    }

    // 3. Add secure field to button
    [button addSubview:field];
    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
        [field.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
        [field.topAnchor constraintEqualToAnchor:button.topAnchor],
        [field.bottomAnchor constraintEqualToAnchor:button.bottomAnchor]
    ]];
    [field setNeedsLayout];
    [field layoutIfNeeded];

    // 4. Locate CanvasView
    UIView *canvas = MGFindCanvasView(field, 0);
    if (!canvas) {
        MGWarnLog(@"Capture", @"CanvasView not found for tag=%ld", (long)button.tag);
        [field removeFromSuperview];
        objc_setAssociatedObject(button, kMGCaptureFieldKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // 5. Configure Canvas
    canvas.userInteractionEnabled = YES;
    canvas.clipsToBounds = NO;
    canvas.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [canvas.leadingAnchor constraintEqualToAnchor:field.leadingAnchor],
        [canvas.trailingAnchor constraintEqualToAnchor:field.trailingAnchor],
        [canvas.topAnchor constraintEqualToAnchor:field.topAnchor],
        [canvas.bottomAnchor constraintEqualToAnchor:field.bottomAnchor]
    ]];

    objc_setAssociatedObject(button, kMGCaptureCanvasKey, canvas, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // 6. Migrate pre-existing subviews to canvas
    for (UIView *child in existing) {
        [child removeFromSuperview];
        [canvas addSubview:child];
    }

    MGLog(@"Capture", @"Secure canvas successfully applied to tag=%ld (%lu pre-existing children moved)",
           (long)button.tag, (unsigned long)existing.count);
    MGLog(@"Capture", @"button=%@<%p> subviews=%@",
           NSStringFromClass(button.class), button, MGCaptureSubviewSummary(button));
    if ([button isKindOfClass:UIButton.class]) {
        UIButton *uiButton = (UIButton *)button;
        MGLog(@"Capture", @"imageView=%@<%p> imageSuperview=%@<%p>",
               NSStringFromClass(uiButton.imageView.class),
               uiButton.imageView,
               NSStringFromClass(uiButton.imageView.superview.class),
               uiButton.imageView.superview);
    }
    MGLog(@"Capture", @"canvas=%@<%p> canvasSubviews=%@",
           NSStringFromClass(canvas.class), canvas, MGCaptureSubviewSummary(canvas));
}

%group MGCaptureHidingHooks

%hook UIView

- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"CaptureHiding.didMoveToWindow");
    // Fast path: 99.9% of views have tag 0 — exit without any ObjC messaging.
    if (!MGCaptureTagMayMatch(self.tag))
        return;
    if (self.window &&
        ![self isKindOfClass:MGChromeButtonClass()] &&
        [MGCaptureHiddenTags() containsObject:@(self.tag)]) {
        MGEnsureSecureCanvas(self);
    }
}

- (void)addSubview:(UIView *)view {
    // Deliberately unscoped: this hooks every UIView in the process, so a scope
    // spanning %orig bills UIKit's own addSubview: work to MartyGram. Our share is
    // the two integer compares below, and measuring those would cost more than
    // they do. The redirect branch, which is the only part that does real work,
    // is scoped instead.
    if (!MGCaptureTagMayMatch(self.tag)) {
        %orig;
        return;
    }
    MG_PERF_SCOPE(@"CaptureHiding.redirect");
    if (![self isKindOfClass:MGChromeButtonClass()] &&
        [MGCaptureHiddenTags() containsObject:@(self.tag)]) {
        // If this is the secure field itself, let it pass
        UITextField *secureField = objc_getAssociatedObject(self, kMGCaptureFieldKey);
        if (view == secureField) {
            %orig;
            return;
        }

        // Ensure canvas is instantiated
        MGEnsureSecureCanvas(self);

        UIView *canvas = objc_getAssociatedObject(self, kMGCaptureCanvasKey);
        if (canvas) {
            // Intercept and redirect the subview into the secure canvas
            [canvas addSubview:view];
            MGLog(@"Capture", @"Redirected subview class=%@ tag=%ld into secure canvas",
                   NSStringFromClass([view class]), (long)self.tag);
        } else {
            // Fallback
            %orig;
        }
    } else {
        %orig;
    }
}

%end

%end

extern "C" void MGInstallCaptureHidingHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        MGLog(@"Capture", @"Installing capture hiding hooks...");
        %init(MGCaptureHidingHooks);
    });
}
