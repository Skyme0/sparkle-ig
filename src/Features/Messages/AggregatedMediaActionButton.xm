#import <objc/runtime.h>

#import "../../InstagramHeaders.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/ActionButton/MGActionButtonConfiguration.h"
#import "../../Features/Instants/InstantsResolver.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

// The aggregated media viewer (IGDirectAggregatedMediaViewerViewController) is the
// full-screen viewer opened when tapping a permanent photo/video in a DM thread
// (camera-roll media, chat-menu media, etc). IG only surfaces its own Save button in
// the title bar when the media is savable, which excludes camera-roll media. This
// feature forces the native Save slot on (via the title-view-model `canSave` flag),
// then drops MartyGram's action button into that exact slot — hiding IG's Save — so
// every photo/video gets the full download / gallery / share menu, in the native
// top-bar position.

static NSInteger const kMGAggregatedActionButtonTag = 921345;
static const void *kMGAggActionButtonMediaKey = &kMGAggActionButtonMediaKey;

static NSString *const kMGAggregatedTitleViewClass =
    @"_TtC44IGDirectAggregatedMediaViewerComponentsSwift52IGDirectAggregatedMediaViewerViewControllerTitleView";

// Stand-in interface for the Swift title view class, which is hooked by its mangled
// runtime name (bound to this symbol in %init below).
@interface MGAggregatedTitleView : UIView
@end

static BOOL MGAggregatedActionButtonEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_action_btn"] && [MGUtils getBoolPref:@"msgs_action_btn_chat_media"];
}

// Snap variant that also points the DASH pipeline at the underlying IGVideo, so the
// download quality picker (MGMediaQualityManager → MGDashParser dashManifestForMedia:)
// can offer the video's quality ladder. The base snap only carries a single progressive
// URL; the IGVideo carries the DASH MPD manifest with every tier.
@interface MGAggregatedResolvedSnap : MGInstantsResolvedSnap
@property (nonatomic, strong) id mgDashVideo;
- (id)martygramDashMedia;
@end

@implementation MGAggregatedResolvedSnap
- (id)martygramDashMedia {
    return self.mgDashVideo;
}
@end

static const void *kMGAggConfigObserverAssocKey = &kMGAggConfigObserverAssocKey;

#pragma mark - Media resolution

// Build a lightweight resolved snap the action button pipeline understands via the
// martygram*URL hint path (see MGEntryFromMediaObject). The current media lives in
// `_mediaDisplayedInUI` (IGDirectAggregatedMedia); its `content`
// (IGDirectAggregatedMediaContent) holds the underlying IGPhoto / IGVideo by ivar.
// In-chat photo/video messages are single-asset (one photo OR one video, no
// carousel) — reshared posts carry a full IGMedia, which the standard pipeline
// resolves directly (including carousels).
static id MGAggregatedResolvedMediaFromController(UIViewController *controller) {
    if (!controller)
        return nil;

    id media = [MGUtils getIvarForObj:controller name:"_mediaDisplayedInUI"];
    if (!media)
        media = MGObjectForSelector(controller, @"mediaDisplayedInUI");
    if (!media)
        return nil;

    id content = MGObjectForSelector(media, @"content");
    if (!content)
        content = [MGUtils getIvarForObj:media name:"_content"];
    if (!content) {
        MGLog(@"AggregatedMedia", @"resolve: no content on media class=%@", MGClassName(media));
        return nil;
    }

    id photo = [MGUtils getIvarForObj:content name:"_photo_photo"];
    id video = [MGUtils getIvarForObj:content name:"_video_video"];
    id reshareMedia = [MGUtils getIvarForObj:content name:"_reshareMedia_media"];

    NSString *mediaPK = MGStringFromValue(MGObjectForSelector(media, @"mediaId"));
    NSDate *timestamp = MGObjectForSelector(media, @"timestamp");

    if (video) {
        NSURL *videoURL = [MGUtils getVideoUrl:video];
        if (videoURL) {
            id overlayPhoto = [MGUtils getIvarForObj:content name:"_video_overlayPhoto"];
            MGAggregatedResolvedSnap *snap = [[MGAggregatedResolvedSnap alloc] init];
            snap.martygramIsVideo = YES;
            snap.martygramVideoURL = videoURL;
            snap.martygramPhotoURL = overlayPhoto ? [MGUtils getPhotoUrl:overlayPhoto] : nil;
            snap.martygramMediaURL = videoURL;
            snap.sourceMediaPK = mediaPK;
            snap.importPostedDate = [timestamp isKindOfClass:[NSDate class]] ? timestamp : nil;
            snap.backingMedia = media;
            snap.mgDashVideo = video; // exposes the DASH manifest to the quality picker
            snap.resolverPath = @"aggregatedMediaViewer.video";
            return snap;
        }
    }

    if (photo) {
        NSURL *photoURL = [MGUtils getPhotoUrl:photo];
        if (photoURL) {
            MGInstantsResolvedSnap *snap = [[MGInstantsResolvedSnap alloc] init];
            snap.martygramIsVideo = NO;
            snap.martygramPhotoURL = photoURL;
            snap.martygramMediaURL = photoURL;
            snap.sourceMediaPK = mediaPK;
            snap.importPostedDate = [timestamp isKindOfClass:[NSDate class]] ? timestamp : nil;
            snap.backingMedia = media;
            snap.resolverPath = @"aggregatedMediaViewer.photo";
            return snap;
        }
    }

    // Reshared posts carry a full IGMedia the standard pipeline can resolve directly.
    if (reshareMedia)
        return reshareMedia;

    MGLog(@"AggregatedMedia", @"resolve: nothing downloadable (mediaId=%@)", mediaPK ?: @"(nil)");
    return nil;
}

static MGActionButtonContext *MGAggregatedActionContext(UIViewController *controller) {
    MGActionButtonContext *context = [[MGActionButtonContext alloc] init];
    context.source = MGActionButtonSourceDirect;
    context.controller = controller;
    context.settingsTitle = MGActionButtonTopicTitleForSource(MGActionButtonSourceDirect);
    context.supportedActions = MGActionButtonSupportedActionsForSource(MGActionButtonSourceDirect);
    context.mediaResolver = ^id(MGActionButtonContext *resolved) {
        return MGAggregatedResolvedMediaFromController(resolved.controller);
    };
    context.bulkMediaResolver = ^id(MGActionButtonContext *resolved) {
        return MGAggregatedResolvedMediaFromController(resolved.controller);
    };
    context.currentIndexResolver = ^NSInteger(__unused MGActionButtonContext *resolved) {
        return 0;
    };
    return context;
}

#pragma mark - Placement

// The native Save slot is only ~24pt, which is a small, easy-to-miss tap target next
// to the author name. Expand the button's hit area to the standard 44pt, centered on
// the native slot so the glyph stays visually in place.
static CGFloat const kMGAggregatedButtonHitSize = 44.0;

static CGRect MGAggregatedButtonFrame(UIView *nativeSave) {
    CGRect base = nativeSave.frame;
    CGFloat w = MAX(kMGAggregatedButtonHitSize, base.size.width);
    CGFloat h = MAX(kMGAggregatedButtonHitSize, base.size.height);
    return CGRectMake(CGRectGetMidX(base) - w / 2.0, CGRectGetMidY(base) - h / 2.0, w, h);
}

// Frame match used only for deciding whether to reposition. Deliberately ignores
// hidden/alpha: during the iOS 26 menu morph UIKit hides the real button and animates
// a snapshot, and we must not treat that transient state as "needs replacing".
static BOOL MGAggregatedFrameMatches(UIButton *button, CGRect frame) {
    if (![button isKindOfClass:[UIButton class]] || !button.superview)
        return NO;
    return ABS(CGRectGetMinX(button.frame) - CGRectGetMinX(frame)) < 0.5 &&
           ABS(CGRectGetMinY(button.frame) - CGRectGetMinY(frame)) < 0.5 &&
           ABS(CGRectGetWidth(button.frame) - CGRectGetWidth(frame)) < 0.5 &&
           ABS(CGRectGetHeight(button.frame) - CGRectGetHeight(frame)) < 0.5;
}

// Title-bar styling: no shadow (the bar isn't over-media chrome), glyph tint follows
// the device light/dark appearance via the dynamic label color.
static void MGStyleAggregatedButton(UIButton *button) {
    if (![button isKindOfClass:[MGChromeButton class]])
        return;
    MGChromeButton *chrome = (MGChromeButton *)button;
    chrome.bubbleColor = UIColor.clearColor;
    chrome.iconTint = UIColor.labelColor;
    chrome.iconView.layer.shadowColor = UIColor.clearColor.CGColor;
    chrome.iconView.layer.shadowOpacity = 0.0;
    chrome.iconView.layer.shadowRadius = 0.0;
    chrome.iconView.layer.shadowOffset = CGSizeZero;
    chrome.iconView.layer.masksToBounds = NO;
}

// Changing the default tap action posts MGActionButtonConfigurationDidChangeNotification;
// the shared pipeline observer reacts by reconfiguring the button, which resets the glyph
// tint to the fixed source color (white). Re-assert our dark-mode tint afterward. The
// double main-queue hop guarantees we run after the pipeline's own async reconfigure
// regardless of notification-observer ordering.
static void MGAggregatedRegisterRestyleObserver(UIButton *button) {
    if (objc_getAssociatedObject(button, kMGAggConfigObserverAssocKey))
        return;
    __weak UIButton *weakButton = button;
    id token = [[NSNotificationCenter defaultCenter] addObserverForName:MGActionButtonConfigurationDidChangeNotification
                                                                object:nil
                                                                 queue:nil
                                                            usingBlock:^(__unused NSNotification *note) {
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                UIButton *strong = weakButton;
                if (strong)
                    MGStyleAggregatedButton(strong);
            });
        });
    }];
    objc_setAssociatedObject(button, kMGAggConfigObserverAssocKey, token, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Drops the MartyGram action button into the title view, occupying the native Save
// button's frame, and hides the native one. Called from the title view's
// -layoutSubviews so it tracks the native slot.
static void MGInstallAggregatedActionButton(UIView *titleView) {
    if (![titleView isKindOfClass:[UIView class]])
        return;

    id saveButtonObj = [MGUtils getIvarForObj:titleView name:"saveButton"];
    UIView *nativeSave = [saveButtonObj isKindOfClass:[UIView class]] ? (UIView *)saveButtonObj : nil;
    UIButton *existing = (UIButton *)[titleView viewWithTag:kMGAggregatedActionButtonTag];

    id delegate = MGObjectForSelector(titleView, @"delegate");
    UIViewController *controller = [delegate isKindOfClass:[UIViewController class]] ? (UIViewController *)delegate : nil;

    if (!MGAggregatedActionButtonEnabled() || !controller || !nativeSave) {
        [existing removeFromSuperview];
        nativeSave.hidden = NO;
        return;
    }

    // Defer until the first media is displayed. Configuring the menu with no media
    // builds it from media-independent actions only (that's the "only Deleted Messages
    // Log shows up" bug: the button is created during the viewer's early layout passes,
    // before `_mediaDisplayedInUI` is set).
    id currentMedia = [MGUtils getIvarForObj:controller name:"_mediaDisplayedInUI"];
    if (!currentMedia && existing == nil)
        return;

    id lastMedia = existing ? objc_getAssociatedObject(existing, kMGAggActionButtonMediaKey) : nil;

    // CRITICAL (iOS 26 menu morph): if our menu button is fully placed AND the media is
    // unchanged, return immediately and touch NOTHING. During the menu open/close
    // animation UIKit temporarily hides the real button and animates a snapshot; any
    // frame/hidden/alpha write here fights that animation and makes the button vanish.
    // Never gate on button.hidden/alpha — those belong to the animation, not us. The
    // media pointer never changes mid-morph, so reconfiguring on media change is safe.
    if (existing && existing.menu != nil && existing.superview == titleView &&
        MGAggregatedFrameMatches(existing, MGAggregatedButtonFrame(nativeSave)) && lastMedia == currentMedia) {
        return;
    }

    UIButton *button = existing;
    if (button == nil) {
        button = MGActionButtonWithTag(titleView, kMGAggregatedActionButtonTag);
        button.translatesAutoresizingMaskIntoConstraints = YES;
        MGAggregatedRegisterRestyleObserver(button);
    }

    // Rebuild the menu whenever the displayed media changes (including the first time
    // real media arrives after an empty early build). Style AFTER configuring:
    // MGConfigureActionButton resets the glyph tint to the fixed source color, so our
    // dark-mode-aware tint has to win by going last.
    if (lastMedia != currentMedia) {
        MGConfigureActionButton(button, MGAggregatedActionContext(controller));
        MGStyleAggregatedButton(button);
        objc_setAssociatedObject(button, kMGAggActionButtonMediaKey, currentMedia, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    nativeSave.hidden = YES;
    button.frame = MGAggregatedButtonFrame(nativeSave);
    [titleView bringSubviewToFront:button];
}

// Force the media savable so IG lays out the native Save slot even for camera-roll
// media (which it would otherwise mark canSave = NO). The title-view model derives
// `canSave` from this flag; the ivar persists across per-item model rebuilds, so
// setting it once before -viewDidLoad is enough. We then hide the native button and
// occupy its frame with MartyGram's button.
static void MGAggregatedForceSavable(UIViewController *controller) {
    if (!controller)
        return;
    @try {
        [controller setValue:@YES forKey:@"allowSavingMedia"];
    } @catch (__unused NSException *exception) {
    }
}

%group MGAggregatedMediaActionButtonHooks

%hook IGDirectAggregatedMediaViewerViewController

- (void)viewDidLoad {
    if (MGAggregatedActionButtonEnabled())
        MGAggregatedForceSavable((UIViewController *)self);
    %orig;
}

- (void)viewWillAppear:(BOOL)animated {
    if (MGAggregatedActionButtonEnabled())
        MGAggregatedForceSavable((UIViewController *)self);
    %orig;
}

// Swiping between items settles on decelerate; nudge the title view to relayout so
// the button reconfigures/repositions for the newly displayed media.
- (void)scrollViewDidEndDecelerating:(id)scrollView {
    %orig;
    if (!MGAggregatedActionButtonEnabled())
        return;
    id titleView = [MGUtils getIvarForObj:self name:"_titleView"];
    if ([titleView isKindOfClass:[UIView class]])
        [(UIView *)titleView setNeedsLayout];
}

%end

%hook MGAggregatedTitleView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"AggregatedMediaActionButton.layoutSubviews");
    if (MGAggregatedActionButtonEnabled()) {
        MGInstallAggregatedActionButton((UIView *)self);
    } else {
        [[(UIView *)self viewWithTag:kMGAggregatedActionButtonTag] removeFromSuperview];
    }
}
%end

%end

extern "C" void MGInstallAggregatedMediaActionButtonHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:@"msgs_action_btn_chat_media"])
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGAggregatedMediaActionButtonHooks,
              MGAggregatedTitleView = objc_getClass(kMGAggregatedTitleViewClass.UTF8String));
    });
}
