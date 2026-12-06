#import "MGStrings.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../Shared/ActionButton/ActionButtonCore.h"
#import "../../Shared/Audio/MGAudioDownloadCoordinator.h"
#import "../../Shared/Audio/MGAudioItem.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/MediaDownload/MGDashParser.h"
#import "../../Shared/UI/MGChrome.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

static NSInteger const kMGAudioPageDownloadButtonTag = 1351;
static const void *kMGAudioPageButtonKey = &kMGAudioPageButtonKey;
static NSString *const kMGAudioPageDefaultActionKey = @"downloads_audio_page_default_action";
static NSString *const kMGAudioPageActionFiles = @"files";
static NSString *const kMGAudioPageActionShare = @"share";
static NSString *const kMGAudioPageActionConvertShare = @"convert_share";
static NSString *const kMGAudioPageActionGallery = @"gallery";
static NSString *const kMGAudioPageActionConvertGallery = @"convert_gallery";
static NSString *const kMGAudioPageActionPlay = @"play";
static NSString *const kMGAudioPageActionCopyURL = @"copy_url";

static id MGAudioPageReadIvar(id object, const char *name) {
    if (!object || !name)
        return nil;
    for (Class cls = [object class]; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        Ivar ivar = class_getInstanceVariable(cls, name);
        if (ivar)
            return object_getIvar(object, ivar);
    }
    return nil;
}

static NSString *MGAudioPageString(id value) {
    if ([value isKindOfClass:NSString.class])
        return [(NSString *)value length] > 0 ? value : nil;
    if ([value respondsToSelector:@selector(stringValue)])
        return [value stringValue];
    return nil;
}

static id MGAudioPageCall(id object, NSString *selectorName) {
    SEL selector = NSSelectorFromString(selectorName);
    if (!object || ![object respondsToSelector:selector])
        return nil;
    return ((id (*)(id, SEL))objc_msgSend)(object, selector);
}

static NSURL *MGAudioPageURL(id object, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        id value = MGAudioPageCall(object, name);
        if (!value) {
            @try {
                value = [object valueForKey:name];
            } @catch (__unused NSException *exception) {
            }
        }
        if ([value isKindOfClass:NSURL.class])
            return value;
        NSString *string = MGAudioPageString(value);
        if (string.length > 0) {
            NSURL *url = [NSURL URLWithString:string];
            if (url)
                return url;
        }
    }
    return nil;
}

static NSURL *MGAudioPageResolveAudioURL(id asset) {
    NSURL *url = MGAudioPageURL(asset, @[ @"audioFileUrl", @"audioFileURL", @"progressiveDownloadURL", @"playableAudioURL", @"audioURL" ]);
    if (url)
        return url;
    NSData *manifestData = MGAudioPageReadIvar(asset, "_dashManifestData");
    if ([manifestData isKindOfClass:NSData.class] && manifestData.length > 0) {
        NSString *xml = [[NSString alloc] initWithData:manifestData encoding:NSUTF8StringEncoding];
        NSArray<MGDashRepresentation *> *reps = [MGDashParser parseManifest:xml ?: @""];
        MGDashRepresentation *best = nil;
        for (MGDashRepresentation *rep in reps) {
            if (![rep.contentType.lowercaseString containsString:@"audio"])
                continue;
            if (!best || rep.bandwidth > best.bandwidth)
                best = rep;
        }
        return best.url;
    }
    return nil;
}

static NSString *MGAudioPageStringForAsset(id asset, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSString *string = MGAudioPageString(MGAudioPageCall(asset, name));
        if (string.length > 0)
            return string;
        @try {
            string = MGAudioPageString([asset valueForKey:name]);
            if (string.length > 0)
                return string;
        } @catch (__unused NSException *exception) {
        }
    }
    return nil;
}

static UIViewController *MGAudioPageControllerForView(UIView *view) {
    Class cls = NSClassFromString(@"IGAudioPageViewController");
    if (!cls)
        return nil;
    UIResponder *responder = view;
    while (responder) {
        if ([responder isKindOfClass:cls])
            return (UIViewController *)responder;
        responder = responder.nextResponder;
    }
    return nil;
}

static MGAudioItem *MGAudioPageItem(NSURL *url, MGGallerySaveMetadata *metadata) {
    MGAudioItem *item = [MGAudioItem itemWithURL:url source:MGAudioSourceAudioPage];
    item.artist = metadata.sourceUsername;
    item.title = metadata.customName;
    item.mediaIdentifier = metadata.sourceMediaPK;
    item.sourceURLString = url.absoluteString;
    return item;
}

static void MGAudioPageRunAction(NSString *action, NSURL *url, UIView *sourceView, MGGallerySaveMetadata *metadata) {
    if (![MGUtils getBoolPref:@"downloads_audio_enabled"] && ![action isEqualToString:kMGAudioPageActionPlay]) {
        MGNotify(kMGNotificationDownloadShare, MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_AUDIO_DOWNLOADS_DISABLED_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return;
    }
    MGAudioItem *item = MGAudioPageItem(url, metadata);
    UIViewController *presenter = MGAudioPageControllerForView(sourceView) ?: topMostController();
    if ([action isEqualToString:kMGAudioPageActionFiles]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionSaveToFiles item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudio];
    } else if ([action isEqualToString:kMGAudioPageActionGallery]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndSaveToGallery item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioGallery];
    } else if ([action isEqualToString:kMGAudioPageActionConvertGallery]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndSaveToGallery item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioGallery];
    } else if ([action isEqualToString:kMGAudioPageActionPlay]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionPlay item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationPlayAudio];
    } else if ([action isEqualToString:kMGAudioPageActionCopyURL]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionCopyURL item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationCopyAudioURL];
    } else if ([action isEqualToString:kMGAudioPageActionConvertShare]) {
        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndShare item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioShare];
    } else {
        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndShare item:item presenter:presenter sourceView:sourceView metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioShare];
    }
}

static NSString *MGAudioPageIconForAction(NSString *action) {
    if ([action isEqualToString:kMGAudioPageActionFiles])
        return @"audio_download";
    if ([action isEqualToString:kMGAudioPageActionGallery])
        return @"martygram_gallery";
    if ([action isEqualToString:kMGAudioPageActionConvertGallery])
        return @"martygram_gallery";
    if ([action isEqualToString:kMGAudioPageActionConvertShare])
        return @"share";
    if ([action isEqualToString:kMGAudioPageActionPlay])
        return @"play";
    if ([action isEqualToString:kMGAudioPageActionCopyURL])
        return @"link";
    return @"action";
}

static UIImage *MGAudioPageMenuIcon(NSString *iconName) {
    return [[[MGAssetUtils menuIconNamed:iconName] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] imageWithTintColor:[UIColor labelColor] renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UIImage *MGAudioPageActionIcon(NSString *identifier, NSString *fallbackIconName) {
    UIImage *actionButtonIcon = MGActionButtonMenuIconForIdentifier(identifier, 22.0);
    if (actionButtonIcon)
        return actionButtonIcon;
    return MGAudioPageMenuIcon(fallbackIconName);
}

static NSDictionary *MGAudioPageResolvedPayload(UIView *sourceView) {
    UIViewController *vc = MGAudioPageControllerForView(sourceView);
    id asset = MGAudioPageReadIvar(vc, "_audioAsset") ?: MGAudioPageReadIvar(vc, "_music") ?
                                                                                             : MGAudioPageReadIvar(vc, "_originalAudio");
    NSURL *url = MGAudioPageResolveAudioURL(asset);
    if (!url) {
        MGNotify(kMGNotificationDownloadShare, MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return nil;
    }

    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = (int16_t)MGGallerySourceAudioPage;
    // `artist` is the owning account (an IGUser on 410, a user fragment on newer
    // builds); `artistDisplayName` is a display name ("Taylor Swift") for songs,
    // which is not a username and must not become one.
    id artist = MGAudioPageCall(asset, @"artist");
    NSString *username = [MGUtils sanitizedInstagramUsername:MGAudioPageStringForAsset(artist, @[ @"username" ])];
    if (username.length > 0) {
        metadata.sourceUsername = username;
        metadata.sourceUserPK = MGAudioPageStringForAsset(artist, @[ @"pk" ]);
    } else {
        NSString *rawArtist = MGAudioPageStringForAsset(asset, @[ @"artistDisplayName", @"username", @"displayArtist" ]);
        metadata.sourceUsername = [MGUtils sanitizedInstagramUsername:rawArtist];
        // A name that is not a handle still names the file; it is never used as
        // profile attribution.
        if (metadata.sourceUsername.length == 0 && rawArtist.length > 0)
            metadata.importFileNameStem = rawArtist;
    }
    metadata.customName = MGAudioPageStringForAsset(asset, @[ @"title", @"originalAudioTitle" ]);
    metadata.sourceMediaPK = MGAudioPageStringForAsset(asset, @[ @"audioAssetId", @"pk", @"id" ]);
    return @{@"url" : url, @"metadata" : metadata};
}

static UIAction *MGAudioPageMenuAction(NSString *title, NSString *action, NSString *iconIdentifier, NSString *fallbackIconName, UIView *sourceView) {
    return [UIAction actionWithTitle:title
                               image:MGAudioPageActionIcon(iconIdentifier, fallbackIconName)
                          identifier:nil
                             handler:^(__unused UIAction *menuAction) {
                                 NSDictionary *payload = MGAudioPageResolvedPayload(sourceView);
                                 NSURL *url = payload[@"url"];
                                 MGGallerySaveMetadata *metadata = payload[@"metadata"];
                                 if (!url || !metadata)
                                     return;
                                 MGAudioPageRunAction(action, url, sourceView, metadata);
                             }];
}

static UIMenu *MGAudioPageMenuForButton(UIButton *button) {
    return [UIMenu menuWithTitle:@""
                           image:nil
                      identifier:nil
                         options:0
                        children:@[
                            MGAudioPageMenuAction(MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES"), kMGAudioPageActionFiles, kMGActionDownloadAudio, @"audio_download", button),
                            MGAudioPageMenuAction(MGL(@"ALERT_ACTION_SHARE_AUDIO"), kMGAudioPageActionShare, kMGActionDownloadAudioShare, @"share", button),
                            MGAudioPageMenuAction(MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY"), kMGAudioPageActionGallery, kMGActionDownloadAudioGallery, @"martygram_gallery", button),
                            MGAudioPageMenuAction(MGL(@"ALERT_ACTION_PLAY_AUDIO"), kMGAudioPageActionPlay, kMGActionPlayAudio, @"play", button),
                            MGAudioPageMenuAction(MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL"), kMGAudioPageActionCopyURL, kMGActionCopyAudioURL, @"link", button)
                        ]];
}

static void MGAudioPageRunDefaultAction(UIView *sourceView) {
    NSString *action = [MGUtils getStringPref:kMGAudioPageDefaultActionKey];
    if (action.length == 0)
        action = kMGAudioPageActionShare;

    NSDictionary *payload = MGAudioPageResolvedPayload(sourceView);
    NSURL *url = payload[@"url"];
    MGGallerySaveMetadata *metadata = payload[@"metadata"];
    if (!url || !metadata)
        return;
    MGAudioPageRunAction(action, url, sourceView, metadata);
}

static UIView *MGAudioPageButtonAnchor(UIView *bar) {
    UIView *share = MGAudioPageReadIvar(bar, "shareButton");
    UIView *save = MGAudioPageReadIvar(bar, "saveButton");
    BOOL shareValid = share && !share.hidden && !CGRectIsEmpty(share.frame);
    BOOL saveValid = save && !save.hidden && !CGRectIsEmpty(save.frame);
    if (shareValid && saveValid) {
        return CGRectGetMinX(save.frame) <= CGRectGetMinX(share.frame) ? save : share;
    }
    return saveValid ? save : (shareValid ? share : nil);
}

static UIColor *MGAudioPageBackgroundColorFromAnchor(UIView *anchor) {
    UIColor *color = anchor.backgroundColor;
    if (color && CGColorGetAlpha(color.CGColor) > 0.01)
        return color;
    if (anchor.layer.backgroundColor && CGColorGetAlpha(anchor.layer.backgroundColor) > 0.01) {
        return [UIColor colorWithCGColor:anchor.layer.backgroundColor];
    }
    return [MGUtils MGColor_InstagramSecondaryBackground];
}

static void MGAudioPagePinEdges(UIView *view, UIView *host) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [view.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:host.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:host.bottomAnchor]
    ]];
}

static UIButton *MGAudioPageButtonForHost(UIView *host) {
    return objc_getAssociatedObject(host, kMGAudioPageButtonKey);
}

static void MGAudioPageInstallButton(UIView *bar) {
    // Master audio-downloads toggle also gates the audio-page button entirely.
    if (![MGUtils getBoolPref:@"downloads_audio_enabled"] ||
        ![MGUtils getBoolPref:@"downloads_audio_page_button"]) {
        [[bar viewWithTag:kMGAudioPageDownloadButtonTag] removeFromSuperview];
        return;
    }
    UIView *anchor = MGAudioPageButtonAnchor(bar);
    UIView *host = [bar viewWithTag:kMGAudioPageDownloadButtonTag];
    UIButton *button = [host isKindOfClass:UIView.class] ? MGAudioPageButtonForHost(host) : nil;
    if (![button isKindOfClass:UIButton.class] || [button isKindOfClass:MGChromeButton.class]) {
        if (host)
            [host removeFromSuperview];
        host = [UIView new];
        host.tag = kMGAudioPageDownloadButtonTag;
        host.translatesAutoresizingMaskIntoConstraints = YES;
        host.clipsToBounds = NO;

        MGChromeCanvas *canvas = [MGChromeCanvas new];
        canvas.userInteractionEnabled = YES;
        [host addSubview:canvas];
        MGAudioPagePinEdges(canvas, host);

        // Keep a native UIButton as the menu source so iOS 26 can morph the
        // button image with the menu, but put it inside MGChromeCanvas so
        // Hide UI on Capture redacts it instead of removing it from screen.
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.showsMenuAsPrimaryAction = NO;
        button.adjustsImageWhenHighlighted = YES;
        [button addTarget:bar action:@selector(mg_audioPageDownloadTapped:) forControlEvents:UIControlEventTouchUpInside];
        [canvas.contentContainer addSubview:button];
        MGAudioPagePinEdges(button, canvas.contentContainer);
        objc_setAssociatedObject(host, kMGAudioPageButtonKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:host];
    }
    if (!anchor) {
        if (CGRectIsEmpty(host.frame)) {
            host.hidden = YES;
        }
        return;
    }

    NSString *defaultAction = [MGUtils getStringPref:kMGAudioPageDefaultActionKey];
    if (defaultAction.length == 0)
        defaultAction = kMGAudioPageActionShare;

    CGFloat side = MAX(28.0, CGRectGetHeight(anchor.frame));

    UIImage *icon = [MGAssetUtils instagramIconNamed:MGAudioPageIconForAction(defaultAction)
                                            pointSize:24.0
                                        renderingMode:UIImageRenderingModeAlwaysTemplate];
    [button setImage:icon forState:UIControlStateNormal];
    button.tintColor = UIColor.labelColor;
    button.backgroundColor = MGAudioPageBackgroundColorFromAnchor(anchor);
    button.layer.cornerRadius = side / 2.0;
    button.clipsToBounds = YES;
    if (!button.menu) {
        button.menu = MGAudioPageMenuForButton(button);
    }
    BOOL isNone = [defaultAction isEqualToString:@"none"];
    button.showsMenuAsPrimaryAction = isNone;

    host.frame = CGRectMake(CGRectGetMinX(anchor.frame) - side - 8.0, CGRectGetMidY(anchor.frame) - side / 2.0, side, side);
    button.hidden = NO;
    host.hidden = NO;
    [bar bringSubviewToFront:host];
}

%group MGAudioPageDownloadHooks

%hook UIView
%new - (void)mg_audioPageDownloadTapped:(UIButton *)sender {
if (sender.showsMenuAsPrimaryAction)
    return;
MGAudioPageRunDefaultAction(sender ?: (UIView *)self);
}
%end

%hook _TtC16IGAudioPageSwift26IGAudioPageHeaderActionBar
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"AudioPageDownload.layoutSubviews");
    // Only install/reposition if the button doesn't exist yet or the anchor moved.
    // Avoid touching the button mid-animation (menu morph) which breaks Liquid Glass.
    UIView *existing = [(UIView *)self viewWithTag:kMGAudioPageDownloadButtonTag];
    if ([existing isKindOfClass:UIView.class] && !existing.hidden && !CGRectIsEmpty(existing.frame)) {
        UIView *anchor = MGAudioPageButtonAnchor((UIView *)self);
        if (anchor) {
            CGFloat side = MAX(28.0, CGRectGetHeight(anchor.frame));
            CGRect expected = CGRectMake(CGRectGetMinX(anchor.frame) - side - 8.0,
                                         CGRectGetMidY(anchor.frame) - side / 2.0,
                                         side, side);
            if (CGRectEqualToRect(existing.frame, expected)) {
                return; // Nothing changed, don't touch the button.
            }
        }
    }
    MGAudioPageInstallButton((UIView *)self);
}
%end

%end

extern "C" void MGInstallAudioPageDownloadHooksIfNeeded(void) {
    if (![MGUtils getBoolPref:@"downloads_audio_enabled"])
        return;
    if (![MGUtils getBoolPref:@"downloads_audio_page_button"])
        return;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGAudioPageDownloadHooks);
    });
}
