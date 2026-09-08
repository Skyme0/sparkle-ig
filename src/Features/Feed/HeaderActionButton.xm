#import "HeaderActionButton.h"
#import "MGStrings.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../InstagramHeaders.h"
#import "../../Shared/Account/MGAccountManager.h"
#import "../../Shared/Downloads/MGDownloadService.h"
#import "../../Shared/Navigation/MGTabConfiguration.h"
#import "../../Shared/Gallery/MGGalleryViewController.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/UI/MGChromeGlassMirror.h"
#import "../../Utils.h"
#import "../Messages/DeletedMessagesLog/MGDeletedMessagesViewController.h"
#import "../Profile/ProfileAnalyzer/MGProfileAnalyzerViewController.h"
#import "../../App/MGPerfMeter.h"

NSString *const kMGHeaderButtonEnabledKey = @"feed_header_button";
NSString *const kMGHeaderButtonDefaultActionKey = @"feed_header_button_default";
NSString *const kMGHeaderButtonDefaultActionMenu = @"menu";

// Destination identifiers double as the suffix of their per-destination pref key.
static NSString *const kMGHeaderDestSettings = @"settings";
static NSString *const kMGHeaderDestAnalyzer = @"analyzer";
static NSString *const kMGHeaderDestGallery = @"gallery";
static NSString *const kMGHeaderDestDeleted = @"deleted";
static NSString *const kMGHeaderDestDownloads = @"downloads";

// IG-bundle icon name for the button's "Open Menu" glyph (same one every other
// MartyGram action button uses for its menu default).
static NSString *const kMGHeaderMenuIconName = @"action";

static NSString *MGHeaderDestPrefKey(NSString *identifier) {
    return [NSString stringWithFormat:@"feed_header_button_dest_%@", identifier];
}

// Layout constants.
static const CGFloat kMGHeaderButtonSide = 44.0;    // button footprint
static const CGFloat kMGHeaderButtonGlyph = 24.0;   // glyph point size
static const CGFloat kMGHeaderButtonSpacing = 8.0;
static const CGFloat kMGHeaderButtonLeftInset = 16.0;

// This button lives in the Direct inbox header, so it is only offered when
// Messages is the one tab the configuration leaves standing.
static BOOL MGIsMessagesOnlyMode(void) {
    return [MGSingleVisibleTabIdentifierFromPreferences() isEqualToString:MGTabIdentifierDirect];
}

static const void *kMGInboxHeaderButtonAssocKey = &kMGInboxHeaderButtonAssocKey;
static const void *kMGInboxHeaderButtonLastFrameAssocKey = &kMGInboxHeaderButtonLastFrameAssocKey;
static const void *kMGInboxHeaderGlassViewKey = &kMGInboxHeaderGlassViewKey;

static const void *kMGHeaderButtonAssocKey = &kMGHeaderButtonAssocKey;
static const void *kMGHeaderButtonConfigSignatureAssocKey = &kMGHeaderButtonConfigSignatureAssocKey;
static const void *kMGHeaderButtonLastFrameAssocKey = &kMGHeaderButtonLastFrameAssocKey;
static const void *kMGHeaderGlassViewKey = &kMGHeaderGlassViewKey;

#pragma mark - Destination model

@interface MGHeaderDestination ()
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconName;   // IG-bundle icon name
@property (nonatomic, copy) NSString *prefKey;
@property (nonatomic, copy) void (^present)(UIWindow *_Nullable);
@end

@implementation MGHeaderDestination
+ (instancetype)destinationWithIdentifier:(NSString *)identifier
                                    title:(NSString *)title
                                 iconName:(NSString *)iconName
                                  present:(void (^)(UIWindow *_Nullable))present {
    MGHeaderDestination *destination = [MGHeaderDestination new];
    destination.identifier = identifier;
    destination.title = title;
    destination.iconName = iconName;
    destination.prefKey = MGHeaderDestPrefKey(identifier);
    destination.present = present;
    return destination;
}
@end

NSArray<MGHeaderDestination *> *MGHeaderButtonAllDestinations(void) {
    static NSArray<MGHeaderDestination *> *destinations;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        destinations = @[
            [MGHeaderDestination destinationWithIdentifier:kMGHeaderDestGallery
                                                      title:MGL(@"DATA_GENERAL_GALLERY_TITLE")
                                                   iconName:@"martygram_gallery"
                                                    present:^(UIWindow *window) {
                                                        [MGGalleryViewController presentGallery];
                                                    }],
            [MGHeaderDestination destinationWithIdentifier:kMGHeaderDestAnalyzer
                                                      title:MGL(@"DATA_GENERAL_PROFILE_ANALYZER_TITLE")
                                                   iconName:@"profile_analyzer"
                                                    present:^(UIWindow *window) {
                                                        [MGProfileAnalyzerViewController presentFromTop];
                                                    }],
            [MGHeaderDestination destinationWithIdentifier:kMGHeaderDestDeleted
                                                      title:MGL(@"ALERT_ACTION_DELETED_MESSAGES")
                                                   iconName:@"channels"
                                                    present:^(UIWindow *window) {
                                                        [MGDeletedMessagesViewController presentFromViewController:nil];
                                                    }],
            [MGHeaderDestination destinationWithIdentifier:kMGHeaderDestDownloads
                                                      title:MGL(@"DOWNLOADS_GENERAL_DOWNLOADS_TITLE")
                                                   iconName:@"download"
                                                    present:^(UIWindow *window) {
                                                        [MGDownloadService presentDownloadsHistorySheet];
                                                    }],
            [MGHeaderDestination destinationWithIdentifier:kMGHeaderDestSettings
                                                      title:MGL(@"FEED_DESTINATIONS_MARTYGRAM_SETTINGS_TITLE")
                                                   iconName:@"settings"
                                                    present:^(UIWindow *window) {
                                                        [MGUtils showSettingsVC:window];
                                                    }],
        ];
    });
    return destinations;
}

NSArray<MGHeaderDestination *> *MGHeaderButtonEnabledDestinations(void) {
    NSMutableArray<MGHeaderDestination *> *enabled = [NSMutableArray array];
    for (MGHeaderDestination *destination in MGHeaderButtonAllDestinations()) {
        if ([MGUtils getBoolPref:destination.prefKey])
            [enabled addObject:destination];
    }
    return enabled;
}

static MGHeaderDestination *MGHeaderDestinationForIdentifier(NSString *identifier) {
    for (MGHeaderDestination *destination in MGHeaderButtonAllDestinations()) {
        if ([destination.identifier isEqualToString:identifier])
            return destination;
    }
    return nil;
}

NSString *MGHeaderButtonResolvedDefaultActionIdentifier(void) {
    NSString *saved = [MGUtils getStringPref:kMGHeaderButtonDefaultActionKey];
    MGHeaderDestination *destination = MGHeaderDestinationForIdentifier(saved);
    if (destination && [MGUtils getBoolPref:destination.prefKey])
        return destination.identifier;
    return kMGHeaderButtonDefaultActionMenu;
}

NSString *MGHeaderButtonDefaultActionTitle(void) {
    NSString *identifier = MGHeaderButtonResolvedDefaultActionIdentifier();
    MGHeaderDestination *destination = MGHeaderDestinationForIdentifier(identifier);
    return destination ? destination.title : MGL(@"FEED_HEADER_ACTION_BUTTON_OPEN_MENU_TEXT");
}

NSString *MGHeaderButtonDefaultActionIconName(void) {
    NSString *identifier = MGHeaderButtonResolvedDefaultActionIdentifier();
    MGHeaderDestination *destination = MGHeaderDestinationForIdentifier(identifier);
    return destination ? destination.iconName : kMGHeaderMenuIconName;
}

#pragma mark - Header button view

// MGChromeButton hosts the glyph in a secure canvas that morphs correctly with
// the iOS 26 menu-glass animation (same base every other MartyGram action button
// uses), so the button never vanishes mid-morph.
@interface MGFeedHeaderActionButton : MGChromeButton
@end

@implementation MGFeedHeaderActionButton
- (void)mg_primaryTapped {
    NSString *defaultAction = [MGUtils getStringPref:kMGHeaderButtonDefaultActionKey];
    MGHeaderDestination *destination = MGHeaderDestinationForIdentifier(defaultAction);
    if (!destination || ![MGUtils getBoolPref:destination.prefKey]) {
        MGLog(@"HeaderButton", @"[MartyGram] Primary tap fired with no valid destination (default=%@)", defaultAction);
        return;
    }
    MGLog(@"HeaderButton", @"[MartyGram] Primary tap → %@", destination.identifier);
    if (destination.present)
        destination.present(self.window);
}
@end

static void MGHeaderFireShortcutHaptic(void) {
    if (![MGUtils getBoolPref:@"tools_shortcut_haptics"])
        return;
    UISelectionFeedbackGenerator *feedback = [UISelectionFeedbackGenerator new];
    [feedback selectionChanged];
}

// Resolve one of a set of KVC-safe getters to a UIView (Swift ivars throw on KVC,
// so we go through selectors and type-check — same pattern as Navigation.xm).
static UIView *MGHeaderSubview(id header, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        SEL getter = NSSelectorFromString(key);
        if (![header respondsToSelector:getter])
            continue;
        id candidate = ((id (*)(id, SEL))objc_msgSend)(header, getter);
        if ([candidate isKindOfClass:[UIView class]])
            return candidate;
    }
    return nil;
}

@interface UIView (MGHeaderButton)
- (MGFeedHeaderActionButton *)mg_headerActionButton;
- (void)mg_installHeaderActionButtonIfNeeded;
- (void)mg_layoutHeaderActionButton;
- (void)mg_configureHeaderActionButton:(MGFeedHeaderActionButton *)button;
- (void)mg_updateHeaderGlass:(MGFeedHeaderActionButton *)button;
@end

@implementation UIView (MGHeaderButton)

- (MGFeedHeaderActionButton *)mg_headerActionButton {
    return objc_getAssociatedObject(self, kMGHeaderButtonAssocKey);
}

- (void)mg_installHeaderActionButtonIfNeeded {
    if ([self mg_headerActionButton])
        return;

    MGFeedHeaderActionButton *button = [[MGFeedHeaderActionButton alloc] initWithSymbol:@""
                                                                                pointSize:kMGHeaderButtonGlyph
                                                                                 diameter:kMGHeaderButtonSide];
    button.accessibilityIdentifier = @"mg-header-action-button";
    button.accessibilityLabel = MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE");
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.bubbleColor = UIColor.clearColor;

    UIView *heart = MGHeaderSubview(self, @[ @"activityButton" ]);
    button.iconTint = heart.tintColor ?: [UIColor labelColor];

    __weak MGFeedHeaderActionButton *weakButton = button;
    button.menuWillDisplayHandler = ^{
        (void)weakButton;
        MGHeaderFireShortcutHaptic();
    };
    [button addTarget:button action:@selector(mg_primaryTapped) forControlEvents:UIControlEventTouchUpInside];

    objc_setAssociatedObject(self, kMGHeaderButtonAssocKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self addSubview:button];
    MGLog(@"HeaderButton", @"[MartyGram] Installed header action button into %@", NSStringFromClass(self.class));

    [self mg_configureHeaderActionButton:button];
}

// Signature of everything the button's menu / glyph depend on, so we only rebuild
// them when the user actually changes prefs — never during a layout/menu morph.
// (IG writes NSUserDefaults nearly every scroll frame, so a defaults-change
// observer is useless here — it would fire constantly; a value compare is what
// actually gates the work.)
static NSString *MGHeaderButtonConfigSignature(NSArray<MGHeaderDestination *> *enabled, NSString *defaultAction) {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (MGHeaderDestination *destination in enabled)
        [ids addObject:destination.identifier];
    NSString *menuIcon = [MGUtils getStringPref:@"general_action_btn_default_menu_icon"];
    return [NSString stringWithFormat:@"%@|%@|%@", [ids componentsJoinedByString:@","], defaultAction ?: @"", menuIcon ?: @""];
}

- (void)mg_configureHeaderActionButton:(MGFeedHeaderActionButton *)button {
    NSArray<MGHeaderDestination *> *enabled = MGHeaderButtonEnabledDestinations();
    NSString *defaultAction = [MGUtils getStringPref:kMGHeaderButtonDefaultActionKey];

    if (enabled.count == 0) {
        button.hidden = YES;
        objc_setAssociatedObject(button, kMGHeaderButtonConfigSignatureAssocKey,
                                 MGHeaderButtonConfigSignature(enabled, defaultAction), OBJC_ASSOCIATION_COPY_NONATOMIC);
        MGLog(@"HeaderButton", @"[MartyGram] No enabled destinations — hiding header button");
        return;
    }
    button.hidden = NO;

    // Build the long-press / tap-to-open menu from the enabled destinations.
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    for (MGHeaderDestination *destination in enabled) {
        UIImage *image = [MGAssetUtils menuIconNamed:destination.iconName];
        __weak MGFeedHeaderActionButton *weakButton = button;
        UIAction *action = [UIAction actionWithTitle:destination.title
                                               image:image
                                          identifier:nil
                                             handler:^(__unused UIAction *unusedAction) {
                                                 MGLog(@"HeaderButton", @"[MartyGram] Menu → %@", destination.identifier);
                                                 if (destination.present)
                                                     destination.present(weakButton.window);
                                             }];
        [actions addObject:action];
    }
    button.menu = [UIMenu menuWithChildren:actions];

    // Resolve the configured default tap action.
    MGHeaderDestination *defaultDestination = MGHeaderDestinationForIdentifier(defaultAction);
    BOOL defaultIsValid = defaultDestination && [enabled containsObject:defaultDestination];

    if (defaultIsValid) {
        // Tap = the chosen destination, long-press = menu. Glyph mirrors the destination.
        button.showsMenuAsPrimaryAction = NO;
        [button setIconResource:defaultDestination.iconName pointSize:kMGHeaderButtonGlyph];
    } else {
        // Tap = open menu, glyph = the MartyGram menu icon.
        button.showsMenuAsPrimaryAction = YES;
        NSString *menuIcon = [MGUtils getStringPref:@"general_action_btn_default_menu_icon"];
        if (menuIcon.length == 0) menuIcon = kMGHeaderMenuIconName;
        [button setIconResource:menuIcon pointSize:kMGHeaderButtonGlyph];
    }

    objc_setAssociatedObject(button, kMGHeaderButtonConfigSignatureAssocKey,
                             MGHeaderButtonConfigSignature(enabled, defaultAction), OBJC_ASSOCIATION_COPY_NONATOMIC);
    // Force one reposition after a reconfigure (glyph swap can change intrinsic state).
    objc_setAssociatedObject(button, kMGHeaderButtonLastFrameAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    MGLog(@"HeaderButton", @"[MartyGram] Configured header button: enabled=%lu default=%@ primaryIsMenu=%@",
           (unsigned long)enabled.count, defaultAction, button.showsMenuAsPrimaryAction ? @"YES" : @"NO");
}

- (void)mg_layoutHeaderActionButton {
    MGFeedHeaderActionButton *button = [self mg_headerActionButton];
    if (!button)
        return;

    // Respect the per-account master toggle at layout time (not just at install):
    // after a live account switch the hooks stay installed, so re-read the toggle
    // for the current account and hide the button on accounts that disabled it.
    if (![MGUtils getBoolPref:kMGHeaderButtonEnabledKey]) {
        button.hidden = YES;
        return;
    }

    // Reconfigure the menu/glyph ONLY when the config signature actually changes —
    // a cheap value compare, not a rebuild. This is what keeps the expensive menu
    // rebuild off the per-frame path (and out of the menu morph). The pref reads
    // for the signature are trivial next to what layoutSubviews already does.
    NSArray<MGHeaderDestination *> *enabled = MGHeaderButtonEnabledDestinations();
    NSString *defaultAction = [MGUtils getStringPref:kMGHeaderButtonDefaultActionKey];
    NSString *signature = MGHeaderButtonConfigSignature(enabled, defaultAction);
    NSString *storedSignature = objc_getAssociatedObject(button, kMGHeaderButtonConfigSignatureAssocKey);
    if (![signature isEqualToString:storedSignature]) {
        [self mg_configureHeaderActionButton:button];
    }
    // No destinations enabled at all → stay hidden regardless of layout.
    if (enabled.count == 0) {
        button.hidden = YES;
        return;
    }

    UIView *heart = MGHeaderSubview(self, @[ @"activityButton" ]);
    UIView *messages = MGHeaderSubview(self, @[ @"directButton" ]);

    // Convert an anchor's bounds into this header's coordinate space so the math
    // holds whether IG parents these buttons directly on the header or nests them
    // in a cluster container. Returns CGRectNull for a missing/detached anchor.
    CGRect (^frameInHeader)(UIView *) = ^CGRect(UIView *anchor) {
        if (!anchor || !anchor.window)
            return CGRectNull;
        return [self convertRect:anchor.bounds fromView:anchor];
    };

    CGRect heartFrame = frameInHeader(heart);
    BOOL haveHeart = !CGRectIsNull(heartFrame) && heartFrame.size.width > 1.0;
    CGRect messagesFrame = frameInHeader(messages);
    BOOL haveMessages = !CGRectIsNull(messagesFrame) && messagesFrame.size.width > 1.0;

    // Tie our button's lifecycle to IG's own nav buttons. When the header collapses
    // on scroll — or uses an immersive/transparent variant — IG fades those buttons
    // out. It does this by animating an ANCESTOR accessory container's alpha (the
    // heart's own alpha stays 1), so reading heart.alpha alone never sees the fade
    // and we'd linger in the status-bar sliver the collapsed header leaves behind.
    // Compute the anchor's effective opacity relative to the header by walking up
    // the superview chain multiplying alphas / honouring hidden, and mirror it.
    UIView *visAnchor = haveHeart ? heart : (haveMessages ? messages : nil);
    if (!visAnchor || !visAnchor.window) {
        button.hidden = YES;
        return;
    }
    CGFloat effectiveAlpha = 1.0;
    BOOL anyHidden = NO;
    for (UIView *v = visAnchor; v && v != self; v = v.superview) {
        effectiveAlpha *= v.alpha;
        if (v.hidden)
            anyHidden = YES;
    }
    if (anyHidden || effectiveAlpha <= 0.01) {
        button.hidden = YES;
        return;
    }
    button.hidden = NO;
    button.alpha = effectiveAlpha;

    CGFloat side = kMGHeaderButtonSide;
    CGFloat centerY = haveHeart ? CGRectGetMidY(heartFrame) : CGRectGetMidY(messagesFrame);

    // The create ("add to story") + button sits on the LEFT of the header, so it's
    // not our anchor. What distinguishes the two layouts is the messages button:
    // standard order keeps messages as a bottom tab (right cluster = heart only),
    // classic order moves create to the bottom bar and puts messages next to the
    // heart. When the right side is that crowded, dock on the far left — and use a
    // FIXED inset there, never the logo (the logo morphs between the wordmark and
    // the "For you" picker, which used to drag the button around, including to the
    // center when the menu opened).
    CGFloat x = haveMessages ? (self.safeAreaInsets.left + kMGHeaderButtonLeftInset)
                             : (CGRectGetMinX(heartFrame) - kMGHeaderButtonSpacing - side);

    CGRect expectedFrame = CGRectMake(floor(x), floor(centerY - side / 2.0), side, side);

    // Frame-equality guard: if we're already parented here at the right frame, do
    // nothing. This is what stops the layout churn / mid-animation reset that makes
    // injected buttons blink out during the iOS 26 menu morph.
    NSValue *lastVal = objc_getAssociatedObject(button, kMGHeaderButtonLastFrameAssocKey);
    CGRect lastFrame = lastVal ? [lastVal CGRectValue] : CGRectNull;
    if (button.superview == self && !CGRectIsNull(lastFrame) && CGRectEqualToRect(expectedFrame, lastFrame)) {
        [self mg_updateHeaderGlass:button];
        return;
    }

    button.frame = expectedFrame;
    objc_setAssociatedObject(button, kMGHeaderButtonLastFrameAssocKey, [NSValue valueWithCGRect:expectedFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self bringSubviewToFront:button];
    MGLog(@"HeaderButton", @"[MartyGram] Laid out header button haveHeart=%@ haveMessages=%@ alpha=%.2f heart=%@ frame=%@",
           haveHeart ? @"YES" : @"NO", haveMessages ? @"YES" : @"NO", effectiveAlpha,
           NSStringFromCGRect(heartFrame), NSStringFromCGRect(expectedFrame));
    [self mg_updateHeaderGlass:button];
}

- (void)mg_updateHeaderGlass:(MGFeedHeaderActionButton *)button {
    UIView *glassView = objc_getAssociatedObject(button, kMGHeaderGlassViewKey);
    if (!glassView) {
        glassView = MGChromeGlassMirrorMakeBubble(@"martygram-header-action-glass");
        if (!glassView) {
            return;
        }
        objc_setAssociatedObject(button, kMGHeaderGlassViewKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    MGChromeGlassMirrorAttach(glassView, button);

    // Adopt the neighbouring IG nav bubble's own effect + ring, and fade with it.
    MGChromeGlassMirrorSync(glassView, self);
}

@end



@interface UIView (MGInboxHeaderButton)
- (MGFeedHeaderActionButton *)mg_inboxHeaderButton;
- (void)mg_installInboxHeaderActionButtonIfNeeded;
- (void)mg_layoutInboxHeaderActionButton;
- (void)mg_updateInboxHeaderGlass:(MGFeedHeaderActionButton *)button;
@end

@implementation UIView (MGInboxHeaderButton)

- (MGFeedHeaderActionButton *)mg_inboxHeaderButton {
    return objc_getAssociatedObject(self, kMGInboxHeaderButtonAssocKey);
}

- (void)mg_installInboxHeaderActionButtonIfNeeded {
    BOOL messagesOnly = [MGUtils getBoolPref:@"interface_show_header_button_in_messages_only"] &&
                         MGIsMessagesOnlyMode();
    if (!messagesOnly) {
        MGFeedHeaderActionButton *button = [self mg_inboxHeaderButton];
        if (button) {
            button.hidden = YES;
            [button removeFromSuperview];
            objc_setAssociatedObject(self, kMGInboxHeaderButtonAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self, kMGInboxHeaderButtonLastFrameAssocKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    if ([self mg_inboxHeaderButton])
        return;

    MGFeedHeaderActionButton *button = [[MGFeedHeaderActionButton alloc] initWithSymbol:@""
                                                                                pointSize:kMGHeaderButtonGlyph
                                                                                 diameter:kMGHeaderButtonSide];
    button.accessibilityIdentifier = @"mg-inbox-header-action-button";
    button.accessibilityLabel = MGL(@"ABOUT_INFORMATION_MARTYGRAM_TITLE");
    button.translatesAutoresizingMaskIntoConstraints = YES;
    button.bubbleColor = UIColor.clearColor;

    UIButton *composer = nil;
    if ([self respondsToSelector:@selector(messageButton)]) {
        composer = [self valueForKey:@"messageButton"];
    }
    button.iconTint = composer.tintColor ?: [UIColor labelColor];

    __weak MGFeedHeaderActionButton *weakButton = button;
    button.menuWillDisplayHandler = ^{
        (void)weakButton;
        MGHeaderFireShortcutHaptic();
    };
    [button addTarget:button action:@selector(mg_primaryTapped) forControlEvents:UIControlEventTouchUpInside];

    objc_setAssociatedObject(self, kMGInboxHeaderButtonAssocKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // v410's IGCustomHeaderView keeps its real content (title, buttons, search
    // bar) inside a dedicated contentView, not as direct subviews of self —
    // self typically only has 1-2 direct children. Host our button there too,
    // so it's a true sibling of the native controls instead of sitting outside
    // whatever compositing/backing contentView itself uses.
    UIView *host = MGHeaderSubview(self, @[ @"contentView" ]) ?: self;
    [host addSubview:button];
    MGLog(@"HeaderButton", @"[MartyGram] Installed inbox header action button into %@ (host=%@)", NSStringFromClass(self.class), NSStringFromClass(host.class));

    [self mg_configureHeaderActionButton:button];
}

- (void)mg_layoutInboxHeaderActionButton {
    MGFeedHeaderActionButton *button = [self mg_inboxHeaderButton];
    if (!button)
        return;

    BOOL messagesOnly = [MGUtils getBoolPref:@"interface_show_header_button_in_messages_only"] &&
                         MGIsMessagesOnlyMode();
    if (!messagesOnly) {
        button.hidden = YES;
        return;
    }

    NSArray<MGHeaderDestination *> *enabled = MGHeaderButtonEnabledDestinations();
    NSString *defaultAction = [MGUtils getStringPref:kMGHeaderButtonDefaultActionKey];
    NSString *signature = MGHeaderButtonConfigSignature(enabled, defaultAction);
    NSString *storedSignature = objc_getAssociatedObject(button, kMGHeaderButtonConfigSignatureAssocKey);
    if (![signature isEqualToString:storedSignature]) {
        [self mg_configureHeaderActionButton:button];
    }
    if (enabled.count == 0) {
        button.hidden = YES;
        return;
    }

    UIButton *composer = nil;
    if ([self respondsToSelector:@selector(messageButton)]) {
        composer = [self valueForKey:@"messageButton"];
    }

    CGRect composerFrame = CGRectNull;
    if (composer && composer.window) {
        composerFrame = [self convertRect:composer.bounds fromView:composer];
    }

    CGFloat side = kMGHeaderButtonSide;
    CGRect expectedFrame;
    if (!CGRectIsNull(composerFrame) && composerFrame.size.width > 1.0) {
        CGFloat rightInset = CGRectGetWidth(self.bounds) - CGRectGetMaxX(composerFrame);
        CGFloat centerY = CGRectGetMidY(composerFrame);
        expectedFrame = CGRectMake(floor(rightInset), floor(centerY - side / 2.0), side, side);
    } else {
        CGFloat leftX = self.safeAreaInsets.left + kMGHeaderButtonLeftInset;
        expectedFrame = CGRectMake(floor(leftX), floor(CGRectGetHeight(self.bounds) / 2.0 - side / 2.0), side, side);
    }

    // v410's inbox header is the legacy Obj-C IGCustomHeaderView subclass,
    // which exposes cameraButton alongside messageButton and never fades or
    // hides those buttons on this screen — unlike v439's Swift header, which
    // can collapse behind a scroll-driven glass effect (that's what the
    // ancestor alpha/hidden walk below exists for). Skip that walk on the
    // legacy header: mirroring it there did nothing but risk hiding MartyGram's
    // button if some transient ancestor state briefly reported hidden/alpha 0.
    BOOL legacyHeader = [self respondsToSelector:@selector(cameraButton)];
    CGFloat effectiveAlpha = 1.0;
    if (!legacyHeader && composer && composer.window) {
        BOOL anyHidden = NO;
        for (UIView *v = composer; v && v != self; v = v.superview) {
            effectiveAlpha *= v.alpha;
            if (v.hidden)
                anyHidden = YES;
        }
        if (anyHidden) {
            button.hidden = YES;
            return;
        }
    }
    button.hidden = NO;
    button.alpha = effectiveAlpha;

    // Mirror the install-time host choice: reparent onto contentView (when the
    // header exposes one) so we're a true sibling of the native controls
    // rather than sitting outside whatever compositing contentView itself
    // uses — the frame math above stays in self's coordinate space and gets
    // converted only for the final assignment.
    UIView *host = MGHeaderSubview(self, @[ @"contentView" ]) ?: self;
    if (button.superview != host) {
        [host addSubview:button];
    }
    CGRect hostFrame = (host == self) ? expectedFrame : [self convertRect:expectedFrame toView:host];

    NSValue *lastVal = objc_getAssociatedObject(button, kMGInboxHeaderButtonLastFrameAssocKey);
    CGRect lastFrame = lastVal ? [lastVal CGRectValue] : CGRectNull;
    if (button.superview == host && !CGRectIsNull(lastFrame) && CGRectEqualToRect(expectedFrame, lastFrame)) {
        // Frame is unchanged, but the native header may have re-inserted its
        // own subviews above ours on this pass (list reload, scroll-driven
        // relayout, etc.) without ever changing our frame. Always re-assert
        // z-order — cheap no-op if we're already frontmost — so MartyGram's
        // button can't silently end up buried behind native chrome.
        [host bringSubviewToFront:button];
        [self mg_updateInboxHeaderGlass:button];
        return;
    }

    button.frame = hostFrame;
    objc_setAssociatedObject(button, kMGInboxHeaderButtonLastFrameAssocKey, [NSValue valueWithCGRect:expectedFrame], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [host bringSubviewToFront:button];
    MGLog(@"HeaderButton", @"[MartyGram] Laid out inbox header button legacy=%@ frame=%@ host=%@ hostFrame=%@ siblingCount=%lu iconImage=%@ iconHidden=%@",
           legacyHeader ? @"YES" : @"NO", NSStringFromCGRect(expectedFrame), NSStringFromClass(host.class),
           NSStringFromCGRect(hostFrame), (unsigned long)host.subviews.count,
           button.iconView.image ? @"YES" : @"NO", button.iconView.hidden ? @"YES" : @"NO");

    [self mg_updateInboxHeaderGlass:button];
}

- (void)mg_updateInboxHeaderGlass:(MGFeedHeaderActionButton *)button {
    UIView *glassView = objc_getAssociatedObject(button, kMGInboxHeaderGlassViewKey);
    if (!glassView) {
        glassView = MGChromeGlassMirrorMakeBubble(@"martygram-inbox-action-glass");
        if (!glassView) {
            return;
        }
        objc_setAssociatedObject(button, kMGInboxHeaderGlassViewKey, glassView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    MGChromeGlassMirrorAttach(glassView, button);

    // Adopt the neighbouring IG nav bubble's own effect + ring, and fade with it.
    MGChromeGlassMirrorSync(glassView, self);
}

@end

#pragma mark - Hooks

%group MGInboxHeaderActionButtonHooks

%hook IGDirectInboxNavigationHeaderView

- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"HeaderActionButton.didMoveToWindow");
    if ([(UIView *)self window])
        [self mg_installInboxHeaderActionButtonIfNeeded];
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"HeaderActionButton.layoutSubviews");
    if ([(UIView *)self window])
        [self mg_installInboxHeaderActionButtonIfNeeded];
    [self mg_layoutInboxHeaderActionButton];
}

%end

%end

%group MGHeaderActionButtonHooks

%hook IGHomeFeedHeaderView

- (void)didMoveToWindow {
    %orig;
    MG_PERF_SCOPE(@"HeaderActionButton.didMoveToWindow2");
    if ([(UIView *)self window])
        [self mg_installHeaderActionButtonIfNeeded];
}

- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"HeaderActionButton.layoutSubviews2");
    // Install here too: the feed header is usually created before our delayed
    // Feed-surface hooks land, so its first didMoveToWindow already fired. Every
    // relayout gives us a reliable, idempotent chance to inject the button.
    if ([(UIView *)self window])
        [self mg_installHeaderActionButtonIfNeeded];
    [self mg_layoutHeaderActionButton];
}

%end

%end

// Depth-first search for the first live view of `cls` under `root`.
static UIView *MGFindViewOfClass(UIView *root, Class cls) {
    if (!root)
        return nil;
    if ([root isKindOfClass:cls])
        return root;
    for (UIView *subview in root.subviews) {
        UIView *match = MGFindViewOfClass(subview, cls);
        if (match)
            return match;
    }
    return nil;
}

// Kick any header that's already on screen when the hooks install, so the button
// appears without waiting for the next relayout / tab switch.
static void MGKickExistingHeader(Class headerClass) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            UIView *header = MGFindViewOfClass(window, headerClass);
            if (!header)
                continue;
            MGLog(@"HeaderButton", @"[MartyGram] Kicking existing header %@", NSStringFromClass(header.class));
            [header mg_installHeaderActionButtonIfNeeded];
            [header setNeedsLayout];
            [header mg_layoutHeaderActionButton];
            return;
        }
        MGLog(@"HeaderButton", @"[MartyGram] No existing header on screen to kick");
    });
}

static void MGKickExistingInboxHeader(Class headerClass) {
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            UIView *header = MGFindViewOfClass(window, headerClass);
            if (!header)
                continue;
            MGLog(@"HeaderButton", @"[MartyGram] Kicking existing inbox header %@", NSStringFromClass(header.class));
            [header mg_installInboxHeaderActionButtonIfNeeded];
            [header setNeedsLayout];
            [header mg_layoutInboxHeaderActionButton];
            return;
        }
    });
}

void MGInstallHeaderActionButtonHooksIfEnabled(void) {
    // Register the account-change observer once, BEFORE the master-toggle gate, so
    // it fires even when the launch account had the button disabled. On a live
    // account switch it (a) re-runs this installer — installing the hooks if the
    // new account has the button enabled — and (b) kicks the on-screen header so it
    // re-reads the new account's per-account prefs (enabled/destinations/default).
    static dispatch_once_t observerOnce;
    dispatch_once(&observerOnce, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:MGAccountDidChangeNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
                                                          MGInstallHeaderActionButtonHooksIfEnabled();
                                                          Class headerClass = MGResolveIGClass(@"IGHomeFeedHeader.IGHomeFeedHeaderView", @"IGHomeFeedHeaderView");
                                                          if (headerClass)
                                                              MGKickExistingHeader(headerClass);
                                                          Class inboxHeaderClass = MGResolveIGClass(@"IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView", @"IGDirectInboxNavigationHeaderView");
                                                          if (inboxHeaderClass)
                                                              MGKickExistingInboxHeader(inboxHeaderClass);
                                                      }];
    });

    BOOL feedEnabled = [MGUtils getBoolPref:kMGHeaderButtonEnabledKey];
    BOOL inboxEnabled = [MGUtils getBoolPref:@"interface_show_header_button_in_messages_only"] &&
                        MGIsMessagesOnlyMode();

    if (!feedEnabled && !inboxEnabled) {
        MGLog(@"HeaderButton", @"[MartyGram] Header action button disabled — skipping install");
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class headerClass = MGResolveIGClass(@"IGHomeFeedHeader.IGHomeFeedHeaderView", @"IGHomeFeedHeaderView");
        if (headerClass) {
            %init(MGHeaderActionButtonHooks, IGHomeFeedHeaderView = headerClass);
            MGLog(@"HeaderButton", @"[MartyGram] Installed header action button hooks class=%@", NSStringFromClass(headerClass));
            MGKickExistingHeader(headerClass);
        } else {
            MGLog(@"HeaderButton", @"[MartyGram] Could not resolve IGHomeFeedHeaderView");
        }

        Class inboxHeaderClass = MGResolveIGClass(@"IGDirectInboxNavigationHeaderView.IGDirectInboxNavigationHeaderView", @"IGDirectInboxNavigationHeaderView");
        if (inboxHeaderClass) {
            %init(MGInboxHeaderActionButtonHooks, IGDirectInboxNavigationHeaderView = inboxHeaderClass);
            MGLog(@"HeaderButton", @"[MartyGram] Installed inbox header action button hooks class=%@", NSStringFromClass(inboxHeaderClass));
            MGKickExistingInboxHeader(inboxHeaderClass);
        } else {
            MGLog(@"HeaderButton", @"[MartyGram] Could not resolve IGDirectInboxNavigationHeaderView");
        }
    });
}
