#import "MGStrings.h"
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../Shared/Audio/MGAudioDownloadCoordinator.h"
#import "../../Shared/Audio/MGAudioItem.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/UI/MGIGAlertPresenter.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"

// Long-press actions on Direct notes (the tray bubbles above the inbox):
//   * Download Audio  — for music / original-audio / listening-now notes.
//   * Copy Note Text  — for text notes.
//
// Modern IG builds open an IGDSPrismMenuView on long press; we inject "Copy text" /
// "Save audio" rows into it, keeping IG's native menu intact.
// The rows are injected at the view level: IG builds the prism menu without routing
// note items through a hookable menu-elements initialiser, so we hook the menu
// view's layout and append our own item views.
//
// IG 410.1.0 is NOT (yet) supported.

#pragma mark - Reflection helpers

static id MGNotesIvarValue(id object, const char *name) {
    if (!object || !name)
        return nil;
    @try {
        for (Class cls = [object class]; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
            Ivar ivar = class_getInstanceVariable(cls, name);
            if (ivar)
                return object_getIvar(object, ivar);
        }
    } @catch (__unused NSException *exception) {
    }
    return nil;
}

static id MGNotesCall(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0)
        return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL MGNotesBoolCall(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0)
        return NO;
    SEL selector = NSSelectorFromString(selectorName);
    if (![object respondsToSelector:selector])
        return NO;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(object, selector);
    } @catch (__unused NSException *exception) {
        return NO;
    }
}

static NSString *MGNotesTrimmedString(id value) {
    NSString *string = nil;
    if ([value isKindOfClass:NSString.class]) {
        string = value;
    } else if ([value isKindOfClass:NSAttributedString.class]) {
        string = [(NSAttributedString *)value string];
    }
    if (!string.length)
        return nil;
    NSString *trimmed = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : nil;
}

static BOOL MGNotesLooksLikeNoteModel(id object) {
    if (!object)
        return NO;
    NSString *name = NSStringFromClass([object class]);
    if (![name containsString:@"Note"])
        return NO;
    return [object respondsToSelector:@selector(text)] &&
           ([object respondsToSelector:NSSelectorFromString(@"pk")] ||
            [object respondsToSelector:NSSelectorFromString(@"noteMusicInfo")] ||
            [object respondsToSelector:NSSelectorFromString(@"noteStyle")]);
}

static id MGNotesResolveNoteModel(id root, NSUInteger depth, NSMutableSet<NSValue *> *visited) {
    if (!root || depth > 4)
        return nil;
    if (MGNotesLooksLikeNoteModel(root))
        return root;

    NSValue *identity = [NSValue valueWithNonretainedObject:root];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    for (NSString *selectorName in @[ @"note", @"noteModel", @"trayItem", @"noteTrayItem",
                                      @"item", @"viewModel", @"noteViewModel", @"model" ]) {
        id nested = MGNotesCall(root, selectorName);
        if (nested && nested != root) {
            id model = MGNotesResolveNoteModel(nested, depth + 1, visited);
            if (model)
                return model;
        }
    }
    return nil;
}

static NSString *MGNotesTextForNoteModel(id noteModel, id trayViewModel) {
    NSString *text = MGNotesTrimmedString(MGNotesCall(noteModel, @"text"));
    if (text)
        return text;
    return MGNotesTrimmedString(MGNotesCall(trayViewModel, @"notesAttributedText"));
}

static BOOL MGNotesHasAudio(id noteModel, id trayViewModel) {
    if (MGNotesBoolCall(trayViewModel, @"hasPlayableAudio") ||
        MGNotesBoolCall(trayViewModel, @"hasMusicNoteOrOriginalAudio")) {
        return YES;
    }
    return MGNotesBoolCall(noteModel, @"hasMusicInfo") ||
           MGNotesBoolCall(noteModel, @"isOriginalAudioNote") ||
           MGNotesBoolCall(noteModel, @"hasListeningNowMusicInfo");
}

static NSString *MGNotesAuthorUsername(id noteModel) {
    id user = MGNotesCall(noteModel, @"user");
    NSString *username = MGNotesTrimmedString(MGNotesCall(user, @"username"));
    if (username)
        return username;
    return MGNotesTrimmedString(MGNotesCall(noteModel, @"artistNameForMusicInfo"));
}

// The note's audio track object. Resolve it via the tray view-model's
// -audioTrackWithUserMap:launcherSet: (nil user map, session launcher set);
// keep the note's music-info accessors as fallbacks for the download coordinator.
static NSArray *MGNotesAudioCandidates(id trayViewModel, id noteModel) {
    if (!MGNotesHasAudio(noteModel, trayViewModel))
        return nil;

    NSMutableArray *candidates = [NSMutableArray array];

    @try {
        SEL twoArg = @selector(audioTrackWithUserMap:launcherSet:);
        SEL oneArg = NSSelectorFromString(@"audioTrackWithUserMap:");
        id track = nil;
        if ([trayViewModel respondsToSelector:twoArg]) {
            id session = [MGUtils activeUserSession];
            id launcherSet = session ? [session valueForKey:@"launcherSet"] : nil;
            track = ((id (*)(id, SEL, id, id))objc_msgSend)(trayViewModel, twoArg, nil, launcherSet);
        } else if ([trayViewModel respondsToSelector:oneArg]) {
            track = ((id (*)(id, SEL, id))objc_msgSend)(trayViewModel, oneArg, nil);
        }
        if (track)
            [candidates addObject:track];
    } @catch (__unused NSException *exception) {
    }

    for (NSString *selectorName in @[ @"musicInfoFromMusicOrListeningNow", @"noteMusicInfo",
                                      @"noteListeningNowMusicInfo" ]) {
        id info = MGNotesCall(noteModel, selectorName);
        if (info)
            [candidates addObject:info];
    }
    if (noteModel)
        [candidates addObject:noteModel];
    if (trayViewModel && trayViewModel != noteModel)
        [candidates addObject:trayViewModel];
    return candidates.count > 0 ? candidates : nil;
}

#pragma mark - Actions

static void MGNotesCopyText(NSString *text) {
    if (!text.length)
        return;
    [UIPasteboard generalPasteboard].string = text;
    MGNotify(kMGNotificationCopyNoteText, MGL(@"MESSAGES_NOTES_ACTIONS_COPIED_NOTE_TEXT"), nil, @"circle_check_filled", MGNotificationToneSuccess);
}

static void MGNotesPresentAudioActions(NSArray *audioCandidates, id noteModel,
                                        UIViewController *presenter, UIView *sourceView) {
    MGAudioItem *item = nil;
    for (id candidate in audioCandidates) {
        if (!candidate)
            continue;
        item = [MGAudioDownloadCoordinator audioItemFromMediaObject:candidate source:MGAudioSourceDMNotes];
        if (item)
            break;
    }
    if (!item) {
        MGNotify(kMGNotificationDownloadShare,
                  MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"),
                  MGL(@"MESSAGES_NOTES_ACTIONS_REFRESH_NOTES_TRAY_TRY_AGAIN_IF_URL_EXPIRED_TEXT"),
                  @"error_filled",
                  MGNotificationToneError);
        return;
    }

    NSString *username = MGNotesAuthorUsername(noteModel);
    if (username.length > 0 && !item.artist.length)
        item.artist = username;

    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = (int16_t)[item gallerySource];
    metadata.sourceUsername = username.length > 0 ? username : (item.artist.length > 0 ? item.artist : @"notes");
    metadata.sourceMediaPK = item.mediaIdentifier;
    metadata.sourceMediaURLString = item.sourceURLString ?: item.url.absoluteString;

    UIViewController *host = presenter ?: topMostController();
    [MGIGAlertPresenter presentActionSheetFromViewController:host
                                                        title:MGL(@"MESSAGES_NOTES_ACTIONS_NOTE_AUDIO_TEXT")
                                                      message:nil
                                                      actions:@[
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionSaveToFiles item:item presenter:host sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudio];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SHARE_AUDIO")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndShare item:item presenter:host sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioShare];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndSaveToGallery item:item presenter:host sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioGallery];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_PLAY_AUDIO")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionPlay item:item presenter:host sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationPlayAudio];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionCopyURL item:item presenter:host sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationCopyAudioURL];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                      style:MGIGAlertActionStyleCancel
                                                                                    handler:nil]
                                                      ]];
}

// Resolves the note's available actions from its tray view model, appending a
// (title, handler-block) pair per enabled+available action, in display order.
static void MGNotesBuildActionLists(id trayViewModel, NSMutableArray<NSString *> *titles, NSMutableArray *handlers) {
    BOOL audioEnabled = [MGUtils getBoolPref:@"msgs_download_notes_audio"] &&
                        [MGUtils getBoolPref:@"downloads_audio_enabled"];
    BOOL copyEnabled = [MGUtils getBoolPref:@"msgs_copy_note_text"];

    id noteModel = MGNotesResolveNoteModel(trayViewModel, 0, [NSMutableSet set]) ?: trayViewModel;
    NSString *text = copyEnabled ? MGNotesTextForNoteModel(noteModel, trayViewModel) : nil;
    NSArray *audioCandidates = audioEnabled ? MGNotesAudioCandidates(trayViewModel, noteModel) : nil;

    if (text) {
        NSString *capturedText = text;
        [titles addObject:MGL(@"MESSAGES_NOTES_ACTIONS_COPY_TEXT")];
        [handlers addObject:[^{
                      MGNotesCopyText(capturedText);
                  } copy]];
    }
    if (audioCandidates) {
        NSArray *capturedAudio = audioCandidates;
        id capturedNote = noteModel;
        [titles addObject:MGL(@"MESSAGES_NOTES_ACTIONS_SAVE_AUDIO_TEXT")];
        [handlers addObject:[^{
                      MGNotesPresentAudioActions(capturedAudio, capturedNote, topMostController(), nil);
                  } copy]];
    }
}

#pragma mark - Prism-menu injection (newer builds)

// The tray long press (via the interaction helper) stashes the note's view model +
// cell and a timestamp; the prism menu view, laid out immediately after, reads them.
static __weak id sMGNotesTrayViewModel = nil;
static __weak UIView *sMGNotesPogCell = nil;
static NSTimeInterval sMGNotesLongPressTime = 0;

static const void *kMGNotesWrapperKey = &kMGNotesWrapperKey;
static const void *kMGNotesExtraHeightKey = &kMGNotesExtraHeightKey;
static const void *kMGNotesTapTargetKey = &kMGNotesTapTargetKey;

static void (*orig_MGNotesDidLongTap4)(id, SEL, id, id, id, long long) = NULL;
static void (*orig_MGNotesPrismLayout)(id, SEL) = NULL;
static CGSize (*orig_MGNotesPrismSizeThatFits)(id, SEL, CGSize) = NULL;
static void (*orig_MGNotesPrismWillMoveToWindow)(id, SEL, id) = NULL;

// Clears the injection stash once the prism menu has consumed it.
static void MGNotesConsumeStash(void) {
    sMGNotesTrayViewModel = nil;
    sMGNotesPogCell = nil;
}

// Backs the injected "Note actions" row: dismisses the prism menu, then opens the
// MartyGram sheet for the stashed note.
@interface MGNotesInjectedTapTarget : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *menuView;
@property (nonatomic, strong) UIControl *wrapper;
@property (nonatomic, copy) void (^handler)(void);
@end

@implementation MGNotesInjectedTapTarget
- (void)mg_tap {
    UIView *menuView = self.menuView;
    void (^handler)(void) = self.handler;
    UIWindow *window = menuView.window;
    [menuView removeFromSuperview];
    window.hidden = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (handler)
            handler();
    });
}

// Recognize alongside IG's own menu gestures (otherwise they swallow our tap), but
// only for touches that land on our injected row.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    return [touch.view isDescendantOfView:self.wrapper];
}
@end

static Class MGNotesResolveClass(NSString *dotted, NSString *mangled) {
    Class cls = objc_getClass(dotted.UTF8String);
    if (!cls && mangled)
        cls = objc_getClass(mangled.UTF8String);
    if (!cls)
        cls = NSClassFromString(dotted);
    return cls;
}

// Builds one injected prism row (a menu item view wrapped in a tappable UIControl)
// for `title`, positioned in `frame` within `container`, running `handler` on tap.
static UIControl *MGNotesBuildRow(Class builderClass, Class itemViewClass, UIView *menuView,
                                   NSString *title, BOOL edrEnabled, CGRect frame, void (^handler)(void)) {
    id builder = ((id (*)(id, SEL, id))objc_msgSend)([builderClass alloc], @selector(initWithTitle:), title);
    builder = ((id (*)(id, SEL, id))objc_msgSend)(builder, @selector(withHandler:), ^{
                                                           });
    id menuItem = ((id (*)(id, SEL))objc_msgSend)(builder, @selector(build));
    if (!menuItem)
        return nil;

    UIView *itemView = ((id (*)(id, SEL, id, BOOL, BOOL, BOOL))objc_msgSend)(
        [itemViewClass alloc], @selector(initWithMenuItem:edrEnabled:isHeader:isSubmenu:), menuItem, edrEnabled, NO, NO);
    if (!itemView)
        return nil;

    UIControl *wrapper = [[UIControl alloc] initWithFrame:frame];
    itemView.frame = wrapper.bounds;
    itemView.userInteractionEnabled = NO;
    [wrapper addSubview:itemView];

    MGNotesInjectedTapTarget *target = [MGNotesInjectedTapTarget new];
    target.menuView = menuView;
    target.wrapper = wrapper;
    target.handler = handler;
    [wrapper addTarget:target action:@selector(mg_tap) forControlEvents:UIControlEventTouchUpInside];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(mg_tap)];
    tap.delegate = target;
    [wrapper addGestureRecognizer:tap];
    // Retain the target for the wrapper's lifetime.
    objc_setAssociatedObject(wrapper, kMGNotesTapTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return wrapper;
}

static void MGNotesPrismLayout(id self, SEL _cmd) {
    if (orig_MGNotesPrismLayout)
        orig_MGNotesPrismLayout(self, _cmd);

    if (objc_getAssociatedObject(self, kMGNotesWrapperKey))
        return; // already injected
    BOOL audioEnabled = [MGUtils getBoolPref:@"msgs_download_notes_audio"] &&
                        [MGUtils getBoolPref:@"downloads_audio_enabled"];
    BOOL copyEnabled = [MGUtils getBoolPref:@"msgs_copy_note_text"];
    if (!audioEnabled && !copyEnabled)
        return;

    id viewModel = sMGNotesTrayViewModel;
    if (!viewModel)
        return;
    if (CACurrentMediaTime() - sMGNotesLongPressTime > 3.0)
        return; // stale / not a note menu

    id elementViews = MGNotesIvarValue(self, "menuElementViews");
    if (![elementViews isKindOfClass:NSArray.class] || [(NSArray *)elementViews count] == 0)
        return;
    UIView *lastItem = [(NSArray *)elementViews lastObject];
    UIView *container = lastItem.superview;
    if (!lastItem || !container)
        return;

    Class builderClass = NSClassFromString(@"IGDSPrismMenuItemBuilder");
    Class itemViewClass = MGNotesResolveClass(@"IGDSPrismMenu.IGDSPrismMenuItemView",
                                               @"_TtC13IGDSPrismMenu21IGDSPrismMenuItemView");
    if (!builderClass || !itemViewClass)
        return;
    if (![builderClass instancesRespondToSelector:@selector(initWithTitle:)] ||
        ![builderClass instancesRespondToSelector:@selector(withHandler:)] ||
        ![builderClass instancesRespondToSelector:@selector(build)] ||
        ![itemViewClass instancesRespondToSelector:@selector(initWithMenuItem:edrEnabled:isHeader:isSubmenu:)]) {
        return;
    }

    // Resolve the note's available actions up front.
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray *handlers = [NSMutableArray array];
    MGNotesBuildActionLists(viewModel, titles, handlers);
    if (titles.count == 0)
        return;

    BOOL edrEnabled = NO;
    Ivar edrIvar = class_getInstanceVariable([lastItem class], "edrEnabled");
    if (edrIvar)
        edrEnabled = ((char *)(__bridge void *)lastItem)[ivar_getOffset(edrIvar)] & 1;

    CGRect lastFrame = lastItem.frame;
    CGFloat rowHeight = lastFrame.size.height;
    CGFloat y = CGRectGetMaxY(lastFrame);
    NSMutableArray<UIControl *> *wrappers = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; i++) {
        CGRect frame = CGRectMake(lastFrame.origin.x, y, lastFrame.size.width, rowHeight);
        void (^handler)(void) = handlers[i];
        UIControl *wrapper = MGNotesBuildRow(builderClass, itemViewClass, (UIView *)self,
                                              titles[i], edrEnabled, frame, handler);
        if (!wrapper)
            continue;
        [container addSubview:wrapper];
        [wrappers addObject:wrapper];
        y += rowHeight;
    }
    if (wrappers.count == 0)
        return;

    // Grow the menu (and every ancestor up to it) to fit the extra rows, and stop
    // them clipping the additions.
    CGFloat extra = rowHeight * wrappers.count;
    UIView *menuView = (UIView *)self;
    CGRect menuFrame = menuView.frame;
    menuFrame.size.height += extra;
    menuView.frame = menuFrame;
    menuView.clipsToBounds = NO;
    for (UIView *view = container; view && view != menuView; view = view.superview) {
        CGRect frame = view.frame;
        frame.size.height += extra;
        view.frame = frame;
        view.clipsToBounds = NO;
    }

    objc_setAssociatedObject(self, kMGNotesWrapperKey, wrappers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, kMGNotesExtraHeightKey, @(extra), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    MGLog(@"Notes", @"[MartyGram] injected %lu note action row(s) into prism menu", (unsigned long)wrappers.count);
    MGNotesConsumeStash();
}

static CGSize MGNotesPrismSizeThatFits(id self, SEL _cmd, CGSize size) {
    CGSize fitted = orig_MGNotesPrismSizeThatFits ? orig_MGNotesPrismSizeThatFits(self, _cmd, size) : size;
    NSNumber *extra = objc_getAssociatedObject(self, kMGNotesExtraHeightKey);
    if (extra)
        fitted.height += extra.doubleValue;
    return fitted;
}

static void MGNotesPrismWillMoveToWindow(id self, SEL _cmd, id window) {
    if (!window) {
        NSArray<UIView *> *wrappers = objc_getAssociatedObject(self, kMGNotesWrapperKey);
        for (UIView *wrapper in wrappers)
            [wrapper removeFromSuperview];
        objc_setAssociatedObject(self, kMGNotesWrapperKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, kMGNotesExtraHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (orig_MGNotesPrismWillMoveToWindow)
        orig_MGNotesPrismWillMoveToWindow(self, _cmd, window);
}

// IGDirectNotesTrayCellInteractionHelper long-tap delegate callback (arg2 = view
// model, arg3 = cell). Stashes them for the prism layout hook.
static void MGNotesDidLongTap(id self, SEL _cmd, id sectionController, id viewModel, id cell, long long position) {
    BOOL audioEnabled = [MGUtils getBoolPref:@"msgs_download_notes_audio"] &&
                        [MGUtils getBoolPref:@"downloads_audio_enabled"];
    BOOL copyEnabled = [MGUtils getBoolPref:@"msgs_copy_note_text"];
    if (audioEnabled || copyEnabled) {
        sMGNotesTrayViewModel = viewModel;
        sMGNotesPogCell = [cell isKindOfClass:UIView.class] ? (UIView *)cell : nil;
        sMGNotesLongPressTime = CACurrentMediaTime();
    }
    if (orig_MGNotesDidLongTap4)
        orig_MGNotesDidLongTap4(self, _cmd, sectionController, viewModel, cell, position);
}

#pragma mark - Install

static void MGNotesInstallPrismViewHooks(void) {
    Class prismViewClass = MGNotesResolveClass(@"IGDSPrismMenu.IGDSPrismMenuView",
                                                @"_TtC13IGDSPrismMenu17IGDSPrismMenuView");
    if (!prismViewClass)
        return;
    MSHookMessageEx(prismViewClass, @selector(layoutSubviews), (IMP)MGNotesPrismLayout, (IMP *)&orig_MGNotesPrismLayout);
    MSHookMessageEx(prismViewClass, @selector(sizeThatFits:), (IMP)MGNotesPrismSizeThatFits, (IMP *)&orig_MGNotesPrismSizeThatFits);
    MSHookMessageEx(prismViewClass, @selector(willMoveToWindow:), (IMP)MGNotesPrismWillMoveToWindow, (IMP *)&orig_MGNotesPrismWillMoveToWindow);
}

extern "C" void MGInstallNotesActionsHooksIfEnabled(void) {
    BOOL audioEnabled = [MGUtils getBoolPref:@"msgs_download_notes_audio"] &&
                        [MGUtils getBoolPref:@"downloads_audio_enabled"];
    BOOL copyEnabled = [MGUtils getBoolPref:@"msgs_copy_note_text"];
    if (!audioEnabled && !copyEnabled)
        return;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Inject into the native prism menu via the interaction helper.
        //
        // NOTE: IG 410.1.0 is not supported. It has no interaction helper and opens
        // an IGActionSheetController (not a prism menu) for the note long press, and
        // resolving/injecting there proved too unreliable — so notes actions are a
        // no-op on 410 until a dependable hook is found.
        Class helperClass = MGNotesResolveClass(@"IGDirectNotesTrayUISwift.IGDirectNotesTrayCellInteractionHelper",
                                                 @"_TtC24IGDirectNotesTrayUISwift38IGDirectNotesTrayCellInteractionHelper");
        SEL longTap = @selector(traySectionController:didLongTapViewModel:pogCell:itemPosition:);
        if (helperClass && ![helperClass instancesRespondToSelector:longTap]) {
            longTap = NSSelectorFromString(@"traySectionController:didLongTapViewModel:userCellNoteView:itemPosition:");
        }
        if (helperClass && [helperClass instancesRespondToSelector:longTap]) {
            MSHookMessageEx(helperClass, longTap, (IMP)MGNotesDidLongTap, (IMP *)&orig_MGNotesDidLongTap4);
            MGNotesInstallPrismViewHooks();
        }
    });
}
