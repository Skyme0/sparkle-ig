#import <UIKit/UIKit.h>
#import "MGStrings.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

// MartyGram's injection point for IG's native Direct menus: the composer's plus/
// overflow menu and the per-message long-press menu. Each row's domain logic
// lives in a coordinator or resolver; this file only decides which rows exist
// and splices them into IG's element arrays.

#import "../../AssetUtils.h"
#import "../../Shared/Audio/MGAudioDMUploadCoordinator.h"
#import "../../Shared/Audio/MGAudioDownloadCoordinator.h"
#import "../../Shared/Audio/MGAudioItem.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/MediaUpload/MGMediaDMUploadCoordinator.h"
#import "../../Shared/Messages/MGDirectAudioResolver.h"
#import "../../Shared/Messages/MGDirectMenuElement.h"
#import "../../Shared/Messages/MGDirectReflection.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "DMGifTitle.h"

static __unsafe_unretained id sMGDMComposerForOverflowMenu = nil;
// Tracked per row: IGDSMenu renders through a prism menu it builds itself, so the
// same composer menu passes through both injection points and each row must be
// claimed by exactly one of them.
static BOOL sMGDMComposerAudioInjected = NO;
static BOOL sMGDMComposerMediaInjected = NO;
static BOOL sMGDMAudioRowPending = NO;
static id sMGDMAudioRowViewModel = nil;

static id (*orig_MGDMPrismMenuViewInit3)(id, SEL, NSArray *, id, BOOL);
static id (*orig_MGDMPrismMenuViewInit5)(id, SEL, NSArray *, id, BOOL, BOOL, BOOL);
static id (*orig_MGDMPrismMenuInit3)(id, SEL, NSArray *, id, BOOL);
static id (*orig_MGDMPrismMenuInit6)(id, SEL, NSArray *, id, BOOL, BOOL, BOOL, BOOL);


static id MGDMComposerSenderTarget(id composer) {
    if ([composer respondsToSelector:@selector(buttonDelegate)]) {
        return ((id (*)(id, SEL))objc_msgSend)(composer, @selector(buttonDelegate));
    }
    // IG 435+: the overflow controller holds a delegate that may be a wrapper
    // around the composer rather than the composer itself.
    id innerComposer = MGDirectValueForSelectorNamed(composer, @"composer");
    if ([innerComposer respondsToSelector:@selector(buttonDelegate)]) {
        return ((id (*)(id, SEL))objc_msgSend)(innerComposer, @selector(buttonDelegate));
    }
    return nil;
}

// The overflow controller's link back to the composer: `_composer` up to IG 434,
// `_delegate` from IG 435 (which is the composer, conforming to the new
// IGDirectComposerOverflowControllerDelegate protocol).
static id MGDMComposerFromOverflowController(id overflowController) {
    return MGDirectIvarValue(overflowController, "_composer")
               ?: MGDirectIvarValue(overflowController, "_delegate");
}

static BOOL MGDMUploadMenuEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_upload_audio_messages"] ||
           [MGUtils getBoolPref:@"msgs_upload_gallery_media"];
}

static id MGDMComposerFromView(id view) {
    if ([view isKindOfClass:%c(IGDirectComposer)])
        return view;
    if ([view isKindOfClass:UIView.class]) {
        for (UIView *candidate = (UIView *)view; candidate; candidate = candidate.superview) {
            if ([candidate isKindOfClass:%c(IGDirectComposer)])
                return candidate;
        }
    }
    return nil;
}

static id MGDMMenuItem(NSString *title, UIImage *image, void (^handler)(id item)) {
    Class menuItemClass = NSClassFromString(@"IGDSMenuItem");
    SEL titleImageHandler = NSSelectorFromString(@"menuItemWithTitle:image:handler:");
    if (menuItemClass && [menuItemClass respondsToSelector:titleImageHandler]) {
        return ((id (*)(id, SEL, id, id, id))objc_msgSend)(menuItemClass, titleImageHandler, title, image, handler);
    }

    SEL initTitleImageHandler = NSSelectorFromString(@"initWithTitle:image:handler:");
    if (menuItemClass && [menuItemClass instancesRespondToSelector:initTitleImageHandler]) {
        return ((id (*)(id, SEL, id, id, id))objc_msgSend)([menuItemClass alloc], initTitleImageHandler, title, image, handler);
    }

    SEL initTitleImageStyleHandler = NSSelectorFromString(@"initWithTitle:image:style:handler:");
    if (menuItemClass && [menuItemClass instancesRespondToSelector:initTitleImageStyleHandler]) {
        return ((id (*)(id, SEL, id, id, NSInteger, id))objc_msgSend)([menuItemClass alloc], initTitleImageStyleHandler, title, image, 0, handler);
    }

    SEL itemTitleStyleBlock = NSSelectorFromString(@"itemWithTitle:style:block:");
    if (menuItemClass && [menuItemClass respondsToSelector:itemTitleStyleBlock]) {
        return ((id (*)(id, SEL, id, NSInteger, id))objc_msgSend)(menuItemClass, itemTitleStyleBlock, title, 0, handler);
    }
    return nil;
}

static id MGDMUploadAudioMenuItemForComposer(id composer) {
    id senderTarget = MGDMComposerSenderTarget(composer);
    BOOL supports = [MGAudioDMUploadCoordinator senderTargetSupportsAudioUpload:senderTarget];
    if (!supports) {
        MGWarnLog(@"AudioUpload", @"Missing direct audio sender on composer delegate: %@", senderTarget);
        return nil;
    }

    __weak id weakComposer = composer;
    return MGDMMenuItem(MGL(@"MESSAGES_AUDIO_UPLOAD_AUDIO_TITLE"), [MGAssetUtils instagramIconNamed:@"audio_upload" pointSize:24.0], ^(__unused id item) {
        id strongComposer = weakComposer;
        if (!strongComposer)
            return;
        UIView *composerView = [strongComposer isKindOfClass:UIView.class] ? (UIView *)strongComposer : nil;
        UIViewController *presenter = (composerView ? [MGUtils viewControllerForAncestralView:composerView] : nil) ?: topMostController();
        [MGAudioDMUploadCoordinator presentUploadPickerForSenderTarget:senderTarget
                                                              presenter:presenter
                                                             sourceView:composerView];
    });
}

static id MGDMUploadMediaMenuItemForComposer(id composer) {
    id senderTarget = MGDMComposerSenderTarget(composer);
    BOOL supports = [MGMediaDMUploadCoordinator senderTargetSupportsMediaUpload:senderTarget];
    if (!supports) {
        MGWarnLog(@"MediaUpload", @"Missing direct media sender on composer delegate: %@", senderTarget);
        return nil;
    }

    __weak id weakComposer = composer;
    return MGDMMenuItem(MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_UPLOAD_PHOTO_TEXT"), [MGAssetUtils instagramIconNamed:@"photo" pointSize:24.0], ^(__unused id item) {
        id strongComposer = weakComposer;
        if (!strongComposer)
            return;
        UIView *composerView = [strongComposer isKindOfClass:UIView.class] ? (UIView *)strongComposer : nil;
        UIViewController *presenter = (composerView ? [MGUtils viewControllerForAncestralView:composerView] : nil) ?: topMostController();
        [MGMediaDMUploadCoordinator presentGalleryUploadPickerForSenderTarget:senderTarget
                                                                     presenter:presenter
                                                                    sourceView:composerView];
    });
}

// Builds the MartyGram items appended to the composer overflow (+) menu, in order.
//
// IGDSMenu carries plain items with no submenu case, but it renders through a
// prism menu it builds from them, so the audio row is left to that later stage
// whenever it can be a submenu there.
static NSArray *MGDMComposerExtraMenuItems(id composer) {
    NSMutableArray *items = [NSMutableArray array];
    BOOL audioPref = [MGUtils getBoolPref:@"msgs_upload_audio_messages"];
    BOOL mediaPref = [MGUtils getBoolPref:@"msgs_upload_gallery_media"];
    if (audioPref && !sMGDMComposerAudioInjected && !MGDirectPrismSubmenuAvailable()) {
        id audioItem = MGDMUploadAudioMenuItemForComposer(composer);
        if (audioItem) {
            [items addObject:audioItem];
            sMGDMComposerAudioInjected = YES;
        }
    }
    if (mediaPref && !sMGDMComposerMediaInjected) {
        id mediaItem = MGDMUploadMediaMenuItemForComposer(composer);
        if (mediaItem) {
            [items addObject:mediaItem];
            sMGDMComposerMediaInjected = YES;
        }
    }
    return items;
}

// The audio rows, in the order they appear in both the submenu and the fallback
// action sheet. Resolution is deferred to tap time so building the menu stays cheap.
static void MGDMRunAudioAction(id viewModel, MGAudioAction action, NSString *notificationIdentifier);

static NSArray<MGDirectMenuAction *> *MGDMAudioActionsForViewModel(id viewModel) {
    __strong id capturedViewModel = viewModel;
    NSArray<NSArray *> *specs = @[
        @[ MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES"), @"audio_download", @(MGAudioActionSaveToFiles), kMGNotificationDownloadAudio ],
        @[ MGL(@"ALERT_ACTION_SHARE_AUDIO"), @"share", @(MGAudioActionConvertAndShare), kMGNotificationDownloadAudioShare ],
        @[ MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY"), @"martygram_gallery", @(MGAudioActionConvertAndSaveToGallery), kMGNotificationDownloadAudioGallery ],
        @[ MGL(@"ALERT_ACTION_PLAY_AUDIO"), @"play", @(MGAudioActionPlay), kMGNotificationPlayAudio ],
        @[ MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL"), @"link", @(MGAudioActionCopyURL), kMGNotificationCopyAudioURL ],
    ];

    NSMutableArray<MGDirectMenuAction *> *actions = [NSMutableArray arrayWithCapacity:specs.count];
    for (NSArray *spec in specs) {
        NSString *title = spec[0];
        MGAudioAction action = (MGAudioAction)[spec[2] integerValue];
        NSString *notificationIdentifier = spec[3];
        MGDirectMenuAction *menuAction =
            [MGDirectMenuAction actionWithTitle:title
                                           image:[MGAssetUtils instagramIconNamed:spec[1] pointSize:24.0]
                                         handler:^{
                                             MGDMRunAudioAction(capturedViewModel, action, notificationIdentifier);
                                         }];
        if (menuAction)
            [actions addObject:menuAction];
    }
    return [actions copy];
}

static void MGDMRunAudioAction(id viewModel, MGAudioAction action, NSString *notificationIdentifier) {
    UIViewController *presenter = topMostController();
    UIView *sourceView = presenter.view;
    MGAudioItem *audioItem = [MGAudioDownloadCoordinator audioItemFromMediaObject:viewModel source:MGAudioSourceDMs];
    if (!audioItem) {
        MGNotify(kMGNotificationDownloadShare,
                  MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"),
                  MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_REFRESH_THREAD_TRY_AGAIN_IF_URL_EXPIRED_TEXT"),
                  @"error_filled",
                  MGNotificationToneError);
        return;
    }

    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    NSString *username = MGDirectAudioResolvedUsername(viewModel);
    metadata.source = (int16_t)[audioItem gallerySource];
    metadata.sourceUsername = username.length > 0 ? username : (audioItem.artist.length > 0 ? audioItem.artist : @"direct");
    metadata.sourceMediaPK = audioItem.mediaIdentifier;
    metadata.sourceMediaURLString = audioItem.sourceURLString ?: audioItem.url.absoluteString;

    [MGAudioDownloadCoordinator performAction:action
                                          item:audioItem
                                     presenter:presenter
                                    sourceView:sourceView
                                      metadata:metadata
                        notificationIdentifier:notificationIdentifier];
}

// Fallback for builds where the menu cannot carry a submenu.
static void MGDMPresentDownloadAudioActionsForViewModel(id viewModel) {
    UIViewController *presenter = topMostController();
    if (![MGAudioDownloadCoordinator bestAudioURLFromMediaObject:viewModel]) {
        MGNotify(kMGNotificationDownloadShare,
                  MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"),
                  MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_REFRESH_THREAD_TRY_AGAIN_IF_URL_EXPIRED_TEXT"),
                  @"error_filled",
                  MGNotificationToneError);
        return;
    }

    NSMutableArray<MGIGAlertAction *> *alertActions = [NSMutableArray array];
    for (MGDirectMenuAction *action in MGDMAudioActionsForViewModel(viewModel)) {
        void (^handler)(void) = action.handler;
        [alertActions addObject:[MGIGAlertAction actionWithTitle:action.title
                                                            style:MGIGAlertActionStyleDefault
                                                          handler:handler]];
    }
    [alertActions addObject:[MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                        style:MGIGAlertActionStyleCancel
                                                      handler:nil]];

    [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                        title:MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE")
                                                      message:nil
                                                      actions:[alertActions copy]];
}

static id MGDMDownloadAudioMenuItemForViewModel(id viewModel) {
    if (![MGUtils getBoolPref:@"downloads_audio_enabled"])
        return nil;
    if (![MGUtils getBoolPref:@"msgs_download_audio_messages"])
        return nil;
    if (![MGAudioDownloadCoordinator bestAudioURLFromMediaObject:viewModel])
        return nil;

    __strong id capturedViewModel = viewModel;
    return MGDMMenuItem(MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_ACTIONS_ACTION"), [MGAssetUtils instagramIconNamed:@"action" pointSize:24.0], ^(__unused id item) {
        MGDMPresentDownloadAudioActionsForViewModel(capturedViewModel);
    });
}

static id MGDMPrismAudioDownloadElement(id templateElement, id viewModel) {
    Class builderClass = NSClassFromString(@"IGDSPrismMenuItemBuilder");
    if (!builderClass || !templateElement || !viewModel)
        return nil;

    // Preferred shape: the actions expand in place, the way IG's own "More" row
    // does, instead of covering the thread with an action sheet.
    id submenu = MGDirectPrismSubmenuElement(templateElement,
                                              MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_ACTIONS_ACTION"),
                                              [MGAssetUtils instagramIconNamed:@"action" pointSize:24.0],
                                              MGDMAudioActionsForViewModel(viewModel));
    if (submenu)
        return submenu;

    SEL initSelector = @selector(initWithTitle:);
    SEL imageSelector = @selector(withImage:);
    SEL handlerSelector = @selector(withHandler:);
    SEL buildSelector = @selector(build);
    if (![builderClass instancesRespondToSelector:initSelector] ||
        ![builderClass instancesRespondToSelector:imageSelector] ||
        ![builderClass instancesRespondToSelector:handlerSelector] ||
        ![builderClass instancesRespondToSelector:buildSelector]) {
        return nil;
    }

    __strong id capturedViewModel = viewModel;
    void (^handler)(void) = ^{
        MGDMPresentDownloadAudioActionsForViewModel(capturedViewModel);
    };

    id builder = ((id (*)(id, SEL, id))objc_msgSend)([builderClass alloc], initSelector, MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_ACTIONS_ACTION"));
    builder = ((id (*)(id, SEL, id))objc_msgSend)(builder, imageSelector, [MGAssetUtils instagramIconNamed:@"action" pointSize:24.0]);
    builder = ((id (*)(id, SEL, id))objc_msgSend)(builder, handlerSelector, handler);
    id menuItem = ((id (*)(id, SEL))objc_msgSend)(builder, buildSelector);
    if (!menuItem)
        return nil;

    id element = [[templateElement class] new];
    Ivar subtypeIvar = class_getInstanceVariable([templateElement class], "_subtype");
    Ivar itemIvar = class_getInstanceVariable([templateElement class], "_item_menuItem");
    if (!element || !subtypeIvar || !itemIvar)
        return nil;

    ptrdiff_t subtypeOffset = ivar_getOffset(subtypeIvar);
    *(uint64_t *)((uint8_t *)(__bridge void *)element + subtypeOffset) =
        *(uint64_t *)((uint8_t *)(__bridge void *)templateElement + subtypeOffset);
    object_setIvar(element, itemIvar, menuItem);
    return element;
}

// The three audio sources as submenu rows, each opening its picker directly.
static NSArray<MGDirectMenuAction *> *MGDMAudioUploadSourceActionsForComposer(id composer, id senderTarget) {
    NSArray<NSArray *> *specs = @[
        @[ MGL(@"ALERT_ACTION_SELECT_PHOTOS"), @"photo", @(MGAudioDMUploadSourcePhotos) ],
        @[ MGL(@"ALERT_ACTION_SELECT_GALLERY"), @"martygram_gallery", @(MGAudioDMUploadSourceGallery) ],
        @[ MGL(@"ALERT_ACTION_SELECT_FILES"), @"folder", @(MGAudioDMUploadSourceFiles) ],
    ];

    __weak id weakComposer = composer;
    NSMutableArray<MGDirectMenuAction *> *actions = [NSMutableArray arrayWithCapacity:specs.count];
    for (NSArray *spec in specs) {
        MGAudioDMUploadSource source = (MGAudioDMUploadSource)[spec[2] integerValue];
        MGDirectMenuAction *action =
            [MGDirectMenuAction actionWithTitle:spec[0]
                                           image:[MGAssetUtils instagramIconNamed:spec[1] pointSize:24.0]
                                         handler:^{
                                             id strongComposer = weakComposer;
                                             if (!strongComposer)
                                                 return;
                                             UIView *composerView = [strongComposer isKindOfClass:UIView.class] ? (UIView *)strongComposer : nil;
                                             UIViewController *presenter = (composerView ? [MGUtils viewControllerForAncestralView:composerView] : nil) ?: topMostController();
                                             [MGAudioDMUploadCoordinator presentUploadPickerForSource:source
                                                                                          senderTarget:senderTarget
                                                                                             presenter:presenter
                                                                                            sourceView:composerView];
                                         }];
        if (action)
            [actions addObject:action];
    }
    return [actions copy];
}

static NSArray *MGDMPrismUploadElementsForComposer(id composer, id templateElement) {
    if (!composer || !templateElement)
        return @[];

    id senderTarget = MGDMComposerSenderTarget(composer);
    NSMutableArray *elements = [NSMutableArray array];

    if (!sMGDMComposerAudioInjected &&
        [MGUtils getBoolPref:@"msgs_upload_audio_messages"] &&
        [MGAudioDMUploadCoordinator senderTargetSupportsAudioUpload:senderTarget]) {
        __weak id weakComposer = composer;
        // The source picker is a submenu where the menu supports one, so choosing
        // a source no longer costs an extra action sheet.
        id audioElement = MGDirectPrismSubmenuElement(templateElement,
                                                       MGL(@"MESSAGES_AUDIO_UPLOAD_AUDIO_TITLE"),
                                                       [MGAssetUtils instagramIconNamed:@"audio_upload" pointSize:24.0],
                                                       MGDMAudioUploadSourceActionsForComposer(composer, senderTarget));
        if (!audioElement) {
            audioElement = MGDirectPrismMenuElement(templateElement,
                                                MGL(@"MESSAGES_AUDIO_UPLOAD_AUDIO_TITLE"),
                                                [MGAssetUtils instagramIconNamed:@"audio_upload"
                                                                        pointSize:24.0],
                                                ^{
                                                    id strongComposer = weakComposer;
                                                    if (!strongComposer)
                                                        return;
                                                    UIView *composerView = [strongComposer isKindOfClass:UIView.class] ? (UIView *)strongComposer : nil;
                                                    UIViewController *presenter = (composerView ? [MGUtils viewControllerForAncestralView:composerView] : nil) ?: topMostController();
                                                    [MGAudioDMUploadCoordinator presentUploadPickerForSenderTarget:senderTarget
                                                                                                          presenter:presenter
                                                                                                         sourceView:composerView];
                                                });
        }
        if (audioElement) {
            [elements addObject:audioElement];
            sMGDMComposerAudioInjected = YES;
        }
    }

    if (!sMGDMComposerMediaInjected &&
        [MGUtils getBoolPref:@"msgs_upload_gallery_media"] &&
        [MGMediaDMUploadCoordinator senderTargetSupportsMediaUpload:senderTarget]) {
        __weak id weakComposer = composer;
        id mediaElement = MGDirectPrismMenuElement(templateElement,
                                                MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_UPLOAD_PHOTO_TEXT"),
                                                [MGAssetUtils instagramIconNamed:@"photo"
                                                                        pointSize:24.0],
                                                ^{
                                                    id strongComposer = weakComposer;
                                                    if (!strongComposer)
                                                        return;
                                                    UIView *composerView = [strongComposer isKindOfClass:UIView.class] ? (UIView *)strongComposer : nil;
                                                    UIViewController *presenter = (composerView ? [MGUtils viewControllerForAncestralView:composerView] : nil) ?: topMostController();
                                                    [MGMediaDMUploadCoordinator presentGalleryUploadPickerForSenderTarget:senderTarget
                                                                                                                 presenter:presenter
                                                                                                                sourceView:composerView];
                                                });
        if (mediaElement) {
            [elements addObject:mediaElement];
            sMGDMComposerMediaInjected = YES;
        }
    }

    return elements;
}

static NSArray *MGDMPrismMenuElementsWithAudioDownload(NSArray *elements) {
    if (!sMGDMAudioRowPending)
        return elements;
    sMGDMAudioRowPending = NO;

    id viewModel = sMGDMAudioRowViewModel;
    sMGDMAudioRowViewModel = nil;
    if (![MGUtils getBoolPref:@"msgs_download_audio_messages"] || ![elements isKindOfClass:NSArray.class] || elements.count == 0) {
        return elements;
    }

    id newElement = MGDMPrismAudioDownloadElement(elements.firstObject, viewModel);
    if (!newElement)
        return elements;

    // A submenu row goes last, where IG puts its own: the overflow panel is
    // anchored to the parent row and expands from the bottom of the menu, so a
    // submenu placed first lands on top of the menu it belongs to.
    NSMutableArray *updated = [NSMutableArray arrayWithArray:elements];
    if (MGDirectMenuContainsMartyGramSubmenu(@[ newElement ])) {
        [updated addObject:newElement];
    } else {
        [updated insertObject:newElement atIndex:0];
    }
    return [updated copy];
}

static NSArray *MGDMPrismMenuElementsWithGifTitle(NSArray *elements) {
    if (![elements isKindOfClass:NSArray.class] || elements.count == 0)
        return elements;

    NSArray *titleElements = MGDMGifTitleElementsForMenu(elements);
    if (titleElements.count == 0)
        return elements;

    NSMutableArray *updated = [NSMutableArray arrayWithArray:titleElements];
    [updated addObjectsFromArray:elements];
    return [updated copy];
}

static NSArray *MGDMPrismMenuElementsWithInjections(NSArray *elements) {
    NSArray *updated = MGDMPrismMenuElementsWithGifTitle(elements);
    updated = MGDMPrismMenuElementsWithAudioDownload(updated);
    if (!MGDMUploadMenuEnabled() || !sMGDMComposerForOverflowMenu ||
        ![updated isKindOfClass:NSArray.class] || updated.count == 0) {
        return updated;
    }

    NSArray *uploadElements = MGDMPrismUploadElementsForComposer(sMGDMComposerForOverflowMenu, updated.firstObject);
    if (uploadElements.count == 0)
        return updated;

    NSMutableArray *merged = [NSMutableArray arrayWithArray:updated];
    [merged addObjectsFromArray:uploadElements];
    return [merged copy];
}

// IG's overflow panel inherits the parent menu's width, which clips MartyGram rows
// that are longer than IG's own. The view can size a submenu to its contents.
static void MGDMAllowSubmenuDynamicWidth(id view, NSArray *elements) {
    SEL selector = @selector(setShouldAllowSubmenuDynamicWidth:);
    if (!MGDirectMenuContainsMartyGramSubmenu(elements) || ![view respondsToSelector:selector])
        return;
    ((void (*)(id, SEL, BOOL))objc_msgSend)(view, selector, YES);
}

static id MGDMPrismMenuViewInit3(id self, SEL _cmd, NSArray *elements, id headerText, BOOL edrEnabled) {
    NSArray *injected = MGDMPrismMenuElementsWithInjections(elements);
    id view = orig_MGDMPrismMenuViewInit3(self, _cmd, injected, headerText, edrEnabled);
    MGDMAllowSubmenuDynamicWidth(view, injected);
    MGDMGifTitleRegisterMenuView(view);
    return view;
}

static id MGDMPrismMenuViewInit5(id self, SEL _cmd, NSArray *elements, id headerText, BOOL edrEnabled, BOOL allowScrollingItems, BOOL allowMixedTextAlignment) {
    NSArray *injected = MGDMPrismMenuElementsWithInjections(elements);
    id view = orig_MGDMPrismMenuViewInit5(self, _cmd, injected, headerText, edrEnabled, allowScrollingItems, allowMixedTextAlignment);
    MGDMAllowSubmenuDynamicWidth(view, injected);
    MGDMGifTitleRegisterMenuView(view);
    return view;
}

static id MGDMPrismMenuInit3(id self, SEL _cmd, NSArray *elements, id headerText, BOOL edrEnabled) {
    id menu = orig_MGDMPrismMenuInit3(self, _cmd, MGDMPrismMenuElementsWithInjections(elements), headerText, edrEnabled);
    MGDMGifTitleRegisterMenuView(menu);
    return menu;
}

// The init IGDSMenu uses for the prism menu behind a composer menu.
static id MGDMPrismMenuInit6(id self,
                              SEL _cmd,
                              NSArray *elements,
                              id headerText,
                              BOOL edrEnabled,
                              BOOL allowScrollingItems,
                              BOOL allowMixedTextAlignment,
                              BOOL enableScrollToDismiss) {
    id menu = orig_MGDMPrismMenuInit6(self,
                                       _cmd,
                                       MGDMPrismMenuElementsWithInjections(elements),
                                       headerText,
                                       edrEnabled,
                                       allowScrollingItems,
                                       allowMixedTextAlignment,
                                       enableScrollToDismiss);
    MGDMGifTitleRegisterMenuView(menu);
    return menu;
}

static void MGDMSetUploadComposerContext(id composer) {
    sMGDMComposerForOverflowMenu = composer;
    sMGDMComposerAudioInjected = NO;
    sMGDMComposerMediaInjected = NO;
}

static void MGDMClearUploadComposerContext(void) {
    sMGDMComposerForOverflowMenu = nil;
    sMGDMComposerAudioInjected = NO;
    sMGDMComposerMediaInjected = NO;
}

// Records the message a long-press menu is being built for, so the prism menu
// init that follows can add the rows that depend on it.
static void MGDMNoteMessageMenuViewModel(id viewModel) {
    MGDMGifTitleNoteMenuViewModel(viewModel);
    if ([MGUtils getBoolPref:@"downloads_audio_enabled"] &&
        [MGUtils getBoolPref:@"msgs_download_audio_messages"] &&
        [MGAudioDownloadCoordinator bestAudioURLFromMediaObject:viewModel]) {
        sMGDMAudioRowPending = YES;
        sMGDMAudioRowViewModel = viewModel;
    }
}

%group MGDirectMessageMenuHooks

%hook IGDirectComposerOverflowController

- (id)_setupMenuItemGroup {
    id composer = MGDMComposerFromOverflowController(self);
    if (!MGDMUploadMenuEnabled() || !composer) {
        return %orig;
    }

    MGDMSetUploadComposerContext(composer);
    id result = %orig;
    MGDMClearUploadComposerContext();
    return result;
}

%end

%hook IGDirectComposer

- (void)menuDidDismiss {
    MGDMClearUploadComposerContext();
    %orig;
}

- (void)_didTapRedesignOverflowButton:(id)button {
    if (!MGDMUploadMenuEnabled()) {
        %orig;
        return;
    }
    MGDMSetUploadComposerContext(self);
    %orig;
}

%end

%hook IGDirectThreadViewController

- (void)inputView:(id)view didTapMoreButton:(id)button {
    id composer = MGDMComposerFromView(view);
    if (!MGDMUploadMenuEnabled() || !composer) {
        %orig;
        return;
    }
    MGDMSetUploadComposerContext(composer);
    %orig;
}

- (void)inputView:(id)view didTapPlusButton:(id)button isExpanded:(_Bool)expanded layoutSpec:(id)layoutSpec {
    id composer = MGDMComposerFromView(view);
    if (!MGDMUploadMenuEnabled() || !composer) {
        if (!expanded)
            MGDMClearUploadComposerContext();
        %orig;
        return;
    }
    if (expanded) {
        MGDMSetUploadComposerContext(composer);
        %orig;
        return;
    }
    %orig;
    MGDMClearUploadComposerContext();
}

- (void)composerOverflowButtonMenuWillPrepareExpandWithPlusButton:(id)button {
    id composer = MGDMComposerFromView(button);
    if (!composer && [button isKindOfClass:UIView.class]) {
        for (UIView *candidate = (UIView *)button; candidate; candidate = candidate.superview) {
            composer = MGDMComposerFromView(candidate);
            if (composer)
                break;
        }
    }
    if (MGDMUploadMenuEnabled() && composer) {
        MGDMSetUploadComposerContext(composer);
    }
    %orig;
}

%end

static id MGDMProcessMenuItems(id menuItems) {
    if (sMGDMComposerForOverflowMenu && [menuItems isKindOfClass:NSArray.class]) {
        NSArray *extraItems = MGDMComposerExtraMenuItems(sMGDMComposerForOverflowMenu);
        if (extraItems.count > 0) {
            NSMutableArray *mutableItems = [(NSArray *)menuItems mutableCopy];
            [mutableItems addObjectsFromArray:extraItems];
            return [mutableItems copy];
        }
    }
    return menuItems;
}

%hook IGDSMenu

- (id)initWithMenuItems:(id)menuItems {
    return %orig(MGDMProcessMenuItems(menuItems));
}

- (id)initWithMenuItems:(id)menuItems edr:(_Bool)edr {
    return %orig(MGDMProcessMenuItems(menuItems), edr);
}

- (id)initWithMenuItems:(id)menuItems edr:(_Bool)edr headerLabelText:(id)headerLabelText {
    return %orig(MGDMProcessMenuItems(menuItems), edr, headerLabelText);
}

- (id)initWithMenuItems:(id)menuItems edr:(_Bool)edr headerLabelText:(id)headerLabelText enableScrollToDismiss:(_Bool)enableScrollToDismiss {
    return %orig(MGDMProcessMenuItems(menuItems), edr, headerLabelText, enableScrollToDismiss);
}

- (id)initWithMenuItemsWithoutUIWindow:(id)menuItems edr:(_Bool)edr headerLabelText:(id)headerLabelText {
    return %orig(MGDMProcessMenuItems(menuItems), edr, headerLabelText);
}

%end

%hook _TtC32IGDirectMessageMenuConfiguration32IGDirectMessageMenuConfiguration

+ (id)menuConfigurationWithEligibleOptions:(id)options
                          messageViewModel:(id)viewModel
                               contentType:(id)contentType
                                 isSticker:(_Bool)isSticker
                            isMusicSticker:(_Bool)isMusicSticker
                          directNuxManager:(id)directNuxManager
                       sessionUserDefaults:(id)sessionUserDefaults
                               launcherSet:(id)launcherSet
                               userSession:(id)userSession
                                tapHandler:(id)tapHandler {
    id config = %orig(options, viewModel, contentType, isSticker, isMusicSticker, directNuxManager, sessionUserDefaults, launcherSet, userSession, tapHandler);
    MGDMNoteMessageMenuViewModel(viewModel);
    return config;
}

// IG 448 renamed the launcherSet: argument to mobileConfig: with the same shape.
+ (id)menuConfigurationWithEligibleOptions:(id)options
                          messageViewModel:(id)viewModel
                               contentType:(id)contentType
                                 isSticker:(_Bool)isSticker
                            isMusicSticker:(_Bool)isMusicSticker
                          directNuxManager:(id)directNuxManager
                       sessionUserDefaults:(id)sessionUserDefaults
                              mobileConfig:(id)mobileConfig
                               userSession:(id)userSession
                                tapHandler:(id)tapHandler {
    id config = %orig(options, viewModel, contentType, isSticker, isMusicSticker, directNuxManager, sessionUserDefaults, mobileConfig, userSession, tapHandler);
    MGDMNoteMessageMenuViewModel(viewModel);
    return config;
}

// IG 456 appended the More submenu tap handlers.
+ (id)menuConfigurationWithEligibleOptions:(id)options
                          messageViewModel:(id)viewModel
                               contentType:(id)contentType
                                 isSticker:(_Bool)isSticker
                            isMusicSticker:(_Bool)isMusicSticker
                          directNuxManager:(id)directNuxManager
                       sessionUserDefaults:(id)sessionUserDefaults
                              mobileConfig:(id)mobileConfig
                               userSession:(id)userSession
                                tapHandler:(id)tapHandler
                     moreSubmenuTapHandler:(id)moreSubmenuTapHandler
                 moreSubmenuItemTapHandler:(id)moreSubmenuItemTapHandler {
    id config = %orig(options, viewModel, contentType, isSticker, isMusicSticker, directNuxManager, sessionUserDefaults, mobileConfig,
                      userSession, tapHandler, moreSubmenuTapHandler, moreSubmenuItemTapHandler);
    MGDMNoteMessageMenuViewModel(viewModel);
    return config;
}

%end

%end

extern "C" void MGInstallDirectMessageMenuHooksIfNeeded(void) {
    // Audio download/upload features sit behind the audio-downloads master switch;
    // gallery photo upload is independent of it.
    BOOL audioFeatureEnabled = [MGUtils getBoolPref:@"downloads_audio_enabled"] &&
                               ([MGUtils getBoolPref:@"msgs_download_audio_messages"] ||
                                [MGUtils getBoolPref:@"msgs_download_notes_audio"] ||
                                [MGUtils getBoolPref:@"msgs_upload_audio_messages"]);
    BOOL mediaUploadEnabled = [MGUtils getBoolPref:@"msgs_upload_gallery_media"];
    if (!audioFeatureEnabled && !mediaUploadEnabled && !MGDMGifTitleEnabled())
        return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGDirectMessageMenuHooks);
        Class prismMenuViewClass = objc_getClass("IGDSPrismMenu.IGDSPrismMenuView");
        SEL init3 = @selector(initWithMenuElements:headerText:edrEnabled:);
        if (prismMenuViewClass && [prismMenuViewClass instancesRespondToSelector:init3]) {
            MSHookMessageEx(prismMenuViewClass,
                            init3,
                            (IMP)MGDMPrismMenuViewInit3,
                            (IMP *)&orig_MGDMPrismMenuViewInit3);
        }
        SEL init5 = @selector(initWithMenuElements:headerText:edrEnabled:allowScrollingItems:allowMixedTextAlignment:);
        if (prismMenuViewClass && [prismMenuViewClass instancesRespondToSelector:init5]) {
            MSHookMessageEx(prismMenuViewClass,
                            init5,
                            (IMP)MGDMPrismMenuViewInit5,
                            (IMP *)&orig_MGDMPrismMenuViewInit5);
        }
        Class prismMenuClass = objc_getClass("IGDSPrismMenu.IGDSPrismMenu");
        if (prismMenuClass && [prismMenuClass instancesRespondToSelector:init3]) {
            MSHookMessageEx(prismMenuClass,
                            init3,
                            (IMP)MGDMPrismMenuInit3,
                            (IMP *)&orig_MGDMPrismMenuInit3);
        }
        SEL init6 = @selector(initWithMenuElements:headerText:edrEnabled:allowScrollingItems:allowMixedTextAlignment:enableScrollToDismiss:);
        if (prismMenuClass && [prismMenuClass instancesRespondToSelector:init6]) {
            MSHookMessageEx(prismMenuClass,
                            init6,
                            (IMP)MGDMPrismMenuInit6,
                            (IMP *)&orig_MGDMPrismMenuInit6);
        }
    });
}
