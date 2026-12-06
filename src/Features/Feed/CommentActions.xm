#import "MGStrings.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../AssetUtils.h"
#import "../../Shared/Downloads/MGDownloadHelpers.h"
#import "../../Shared/Gallery/MGGalleryFile.h"
#import "../../Shared/Gallery/MGGalleryOriginController.h"
#import "../../Shared/Gallery/MGGallerySaveMetadata.h"
#import "../../Shared/Giphy/MGGiphyMetadata.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"

static NSString *const kMGCommentCopyTextPref = @"general_comments_copy_text";
static NSString *const kMGCommentMediaActionsPref = @"general_comments_media_actions";
static NSString *const kMGCommentGIFTitlePref = @"general_comments_gif_title";

static id MGCommentObjectForSelector(id object, NSString *selectorName) {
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

static BOOL MGCommentBoolForSelector(id object, NSString *selectorName) {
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

static id MGCommentObjectForIvar(id object, NSString *ivarName) {
    if (!object || ivarName.length == 0)
        return nil;
    Ivar ivar = class_getInstanceVariable([object class], ivarName.UTF8String);
    return ivar ? object_getIvar(object, ivar) : nil;
}

static NSString *MGCommentStringValue(id value) {
    if ([value isKindOfClass:NSString.class])
        return value;
    if ([value isKindOfClass:NSURL.class])
        return [(NSURL *)value absoluteString];
    if ([value respondsToSelector:@selector(stringValue)])
        return [value stringValue];
    return nil;
}

static NSString *MGCommentStringForSelector(id object, NSString *selectorName) {
    return MGCommentStringValue(MGCommentObjectForSelector(object, selectorName));
}

static UIImage *MGCommentIcon(NSString *name) {
    // menuIconNamed: avoids the UIGraphicsImageRenderer downscale that iOS 16's
    // UIMenu renders blank for vector-backed (.svg) glyphs. See MGAssetUtils.
    return [MGAssetUtils menuIconNamed:name];
}

static id MGCommentLongPressedComment(id controller) {
    return MGCommentObjectForIvar(controller, @"_longPressedComment");
}

static NSString *MGCommentAttachmentURLString(id comment) {
    id attachment = MGCommentObjectForSelector(comment, @"commentAttachment");
    if (!attachment)
        attachment = MGCommentObjectForIvar(comment, @"_commentAttachment");
    if (!attachment)
        return nil;

    NSString *urlString = MGCommentStringForSelector(attachment, @"imageURL");
    if (urlString.length == 0) {
        urlString = MGCommentStringValue(MGCommentObjectForIvar(attachment, @"_image_imageURL"));
    }
    return urlString;
}

static NSString *MGCommentPhotoURLString(id comment) {
    id apiCommentDict = MGCommentObjectForSelector(comment, @"apiCommentDict");
    id mediaCommentInfo = MGCommentObjectForSelector(apiCommentDict, @"mediaCommentInfo");
    id media = MGCommentObjectForSelector(mediaCommentInfo, @"media");
    if (media) {
        NSURL *url = [MGUtils getPhotoUrlForMedia:media];
        if (!url) {
            id photoObject = MGCommentObjectForSelector(media, @"photo");
            if (photoObject)
                url = [MGUtils getPhotoUrl:photoObject];
        }
        if (!url) {
            id imageSpecifier = MGCommentObjectForSelector(media, @"imageSpecifier");
            NSString *specURLString = MGCommentStringForSelector(imageSpecifier, @"url");
            if (specURLString.length > 0)
                url = [NSURL URLWithString:specURLString];
        }
        if (url)
            return url.absoluteString;
    }

    return MGCommentAttachmentURLString(comment);
}

static UIImage *MGCommentUserUploadedImage(id comment) {
    id image = MGCommentObjectForSelector(comment, @"userUploadedImage");
    return [image isKindOfClass:[UIImage class]] ? (UIImage *)image : nil;
}

static MGGallerySaveMetadata *MGCommentMediaMetadata(id comment, NSString *mediaID, NSString *mediaURLString) {
    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = (int16_t)MGGallerySourceComments;
    metadata.sourceMediaPK = mediaID;
    metadata.sourceMediaURLString = mediaURLString;

    id user = MGCommentObjectForSelector(comment, @"user");
    NSString *username = MGCommentStringForSelector(user, @"username");
    [MGGalleryOriginController populateProfileMetadata:metadata username:username user:user];
    return metadata;
}

static void MGCommentDownloadMediaURL(NSURL *url, NSString *extension, MGGallerySaveMetadata *metadata, MGDownloadDestination destination) {
    if (!url)
        return;
    [MGDownloadHelpers downloadURL:url
                          extension:extension
                        destination:destination
                           metadata:metadata
                     notificationID:kMGNotificationDownloadGallery
                          presenter:nil
                      sourceSurface:MGDownloadSourceSurfaceComments];
}

static void MGCommentDownloadLocalImage(UIImage *image, MGGallerySaveMetadata *metadata, MGDownloadDestination destination) {
    if (!image)
        return;
    NSString *stagedPath = [MGDownloadHelpers stageImageForDownload:image];
    if (!stagedPath)
        return;
    [MGDownloadHelpers submitLocalFileURL:[NSURL fileURLWithPath:stagedPath]
                                 extension:@"png"
                               destination:destination
                                  metadata:metadata
                            notificationID:kMGNotificationDownloadGallery
                                 presenter:nil
                                anchorView:nil
                             sourceSurface:MGDownloadSourceSurfaceComments];
}

static UIAction *MGCommentAction(NSString *title, NSString *iconName, void (^handler)(void)) {
    return [UIAction actionWithTitle:title
                               image:MGCommentIcon(iconName)
                          identifier:nil
                             handler:^(__unused UIAction *action) {
                                 if (handler)
                                     handler();
                             }];
}

/// Row shown once the Giphy lookup resolves: the GIF's name, the channel that
/// uploaded it as a subtitle, and a tap that copies the name.
static UIAction *MGCommentGIFTitleAction(MGGiphyMetadata *metadata) {
    UIAction *action = MGCommentAction(metadata.title, @"info", ^{
        UIPasteboard.generalPasteboard.string = metadata.title;
        MGNotify(kMGNotificationCopyGIFTitle, MGL(@"FEED_COMMENT_ACTIONS_GIF_TITLE_COPIED_TITLE"), nil, @"copy_filled", MGNotificationToneSuccess);
    });
    if (metadata.author.length > 0) {
        action.subtitle = [NSString stringWithFormat:MGL(@"FEED_COMMENT_ACTIONS_VALUE_FORMAT"), metadata.author];
    }
    return action;
}

static UIAction *MGCommentGIFTitleUnavailableAction(void) {
    UIAction *action = MGCommentAction(MGL(@"FEED_COMMENT_ACTIONS_TITLE_UNAVAILABLE_TITLE"), @"info", nil);
    action.attributes = UIMenuElementAttributesDisabled;
    return action;
}

/// Inline section that resolves the GIF's title only once the menu is actually
/// opened. The lookup is a request to giphy.com, so it must stay tied to this
/// deliberate user action rather than running while GIFs scroll past.
static NSArray<UIMenuElement *> *MGCommentGIFTitleElements(NSString *gifID) {
    if (gifID.length == 0 || ![MGUtils getBoolPref:kMGCommentGIFTitlePref])
        return @[];

    MGGiphyMetadata *cached = [MGGiphyMetadataResolver cachedMetadataForGifMediaId:gifID];
    if (cached)
        return @[ MGCommentGIFTitleAction(cached) ];

    UIDeferredMenuElement *element = [UIDeferredMenuElement
        elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *elements)) {
            [MGGiphyMetadataResolver resolveMetadataForGifMediaId:gifID
                                                        completion:^(MGGiphyMetadata *metadata) {
                                                            completion(@[ metadata ? MGCommentGIFTitleAction(metadata)
                                                                                   : MGCommentGIFTitleUnavailableAction() ]);
                                                        }];
        }];
    return @[ element ];
}

static NSArray<UIMenuElement *> *MGCommentMediaActionItems(id comment, NSURL *url, NSString *extension, UIImage *localImage, NSString *mediaID, NSString *copyLinkTitle, NSString *linkURLString, NSString *copyLinkToastMessage) {
    MGGallerySaveMetadata *metadata = MGCommentMediaMetadata(comment, mediaID, url.absoluteString);
    void (^performDownload)(MGDownloadDestination) = ^(MGDownloadDestination destination) {
        if (url) {
            MGCommentDownloadMediaURL(url, extension, metadata, destination);
        } else if (localImage) {
            MGCommentDownloadLocalImage(localImage, metadata, destination);
        }
    };

    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    [actions addObject:MGCommentAction(MGL(@"FEED_COMMENT_ACTIONS_SAVE_PHOTOS_TEXT"), @"download", ^{
                 performDownload(MGDownloadDestinationPhotos);
             })];
    [actions addObject:MGCommentAction(@"Share", @"share", ^{
                 performDownload(MGDownloadDestinationShare);
             })];
    [actions addObject:MGCommentAction(MGL(@"FEED_COMMENT_ACTIONS_SAVE_GALLERY_TEXT"), @"martygram_gallery", ^{
                 performDownload(MGDownloadDestinationGallery);
             })];
    [actions addObject:MGCommentAction(MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT"), @"copy", ^{
                 performDownload(MGDownloadDestinationClipboard);
             })];

    if (linkURLString.length > 0) {
        [actions addObject:MGCommentAction(copyLinkTitle, @"link", ^{
                     UIPasteboard.generalPasteboard.string = linkURLString;
                     MGNotify(kMGNotificationCopyGIFLink, copyLinkToastMessage, nil, @"copy_filled", MGNotificationToneSuccess);
                 })];
    }

    return actions;
}

static id (*MGOriginalCommentContextMenu)(id, SEL, id, id, CGPoint);

static id MGCommentContextMenu(id self, SEL _cmd, id collectionView, id indexPath, CGPoint point) {
    UIContextMenuConfiguration *configuration = MGOriginalCommentContextMenu(self, _cmd, collectionView, indexPath, point);
    if (!configuration)
        return nil;

    id comment = MGCommentLongPressedComment(self);
    NSString *text = MGCommentStringForSelector(comment, @"text");
    BOOL mediaActionsEnabled = [MGUtils getBoolPref:kMGCommentMediaActionsPref];

    NSString *gifID = MGCommentStringForSelector(comment, @"gifMediaId");
    NSString *gifURLString = gifID.length > 0 ? MGCommentAttachmentURLString(comment) : nil;
    BOOL offersGIFActions = mediaActionsEnabled && gifURLString.length > 0;

    NSString *photoURLString = nil;
    UIImage *photoLocalImage = nil;
    BOOL offersPhotoActions = NO;
    if (!offersGIFActions && gifID.length == 0) {
        photoURLString = MGCommentPhotoURLString(comment);
        if (photoURLString.length == 0) {
            photoLocalImage = MGCommentUserUploadedImage(comment);
        }
        BOOL isPhotoComment = MGCommentBoolForSelector(comment, @"isPhotoComment");
        offersPhotoActions = mediaActionsEnabled && (isPhotoComment || photoURLString.length > 0 || photoLocalImage != nil);
    }

    // Independent of the media actions toggle: the title is useful even when the
    // download actions are switched off.
    NSArray<UIMenuElement *> *gifTitleElements = MGCommentGIFTitleElements(gifID);

    BOOL offersCopyText = text.length > 0 && [MGUtils getBoolPref:kMGCommentCopyTextPref];
    if (!offersCopyText && !offersGIFActions && !offersPhotoActions && gifTitleElements.count == 0)
        return configuration;

    UIContextMenuActionProvider originalProvider = [configuration valueForKey:@"actionProvider"];
    id<NSCopying> identifier = [configuration valueForKey:@"identifier"];
    UIContextMenuContentPreviewProvider previewProvider = [configuration valueForKey:@"previewProvider"];
    UIContextMenuActionProvider actionProvider = ^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIMenu *baseMenu = originalProvider ? originalProvider(suggestedActions) : [UIMenu menuWithChildren:suggestedActions];
        NSMutableArray<UIMenuElement *> *extraActions = [NSMutableArray array];

        [extraActions addObjectsFromArray:gifTitleElements];

        if (offersCopyText) {
            [extraActions addObject:MGCommentAction(MGL(@"GENERAL_COMMENTS_COPY_COMMENT_TITLE"), @"copy", ^{
                              UIPasteboard.generalPasteboard.string = text;
                              MGNotify(kMGNotificationCopyComment, MGL(@"FEED_COMMENT_ACTIONS_COMMENT_COPIED_TEXT"), nil, @"copy_filled", MGNotificationToneSuccess);
                          })];
        }

        if (offersGIFActions) {
            NSURL *gifURL = [NSURL URLWithString:gifURLString];
            NSString *pageURLString = gifID.length > 0 ? [NSString stringWithFormat:@"https://giphy.com/gifs/%@", gifID] : gifURLString;
            NSArray<UIMenuElement *> *gifActions = MGCommentMediaActionItems(comment, gifURL, @"gif", nil, gifID, MGL(@"FEED_COMMENT_ACTIONS_COPY_GIF_LINK_TEXT"), pageURLString, MGL(@"FEED_COMMENT_ACTIONS_GIF_LINK_COPIED_TEXT"));
            [extraActions addObject:[UIMenu menuWithTitle:MGL(@"MENU_GIF_ACTIONS")
                                                    image:MGCommentIcon(@"action")
                                               identifier:nil
                                                  options:0
                                                 children:gifActions]];
        } else if (offersPhotoActions) {
            NSURL *photoURL = photoURLString.length > 0 ? [NSURL URLWithString:photoURLString] : nil;
            NSString *extension = photoURL.pathExtension.length > 0 ? photoURL.pathExtension : @"jpg";
            NSArray<UIMenuElement *> *photoActions = MGCommentMediaActionItems(comment, photoURL, extension, photoLocalImage, nil, MGL(@"FEED_COMMENT_ACTIONS_COPY_DOWNLOAD_URL_TEXT"), photoURLString, MGL(@"FEED_COMMENT_ACTIONS_DOWNLOAD_URL_COPIED_TEXT"));
            [extraActions addObject:[UIMenu menuWithTitle:MGL(@"MENU_PHOTO_ACTIONS")
                                                    image:MGCommentIcon(@"action")
                                               identifier:nil
                                                  options:0
                                                 children:photoActions]];
        }

        if (extraActions.count == 0)
            return baseMenu;
        UIMenu *inlineMenu = [UIMenu menuWithTitle:@""
                                             image:nil
                                        identifier:nil
                                           options:UIMenuOptionsDisplayInline
                                          children:extraActions];
        NSMutableArray<UIMenuElement *> *children = [baseMenu.children mutableCopy] ?: [NSMutableArray array];
        NSUInteger insertionIndex = children.count > 0 ? children.count - 1 : 0;
        [children insertObject:inlineMenu atIndex:insertionIndex];
        return [baseMenu menuByReplacingChildren:children];
    };

    return [UIContextMenuConfiguration configurationWithIdentifier:identifier
                                                   previewProvider:previewProvider
                                                    actionProvider:actionProvider];
}

extern "C" void MGInstallCommentActionsHooksIfEnabled(void) {
    if (![MGUtils getBoolPref:kMGCommentCopyTextPref] &&
        ![MGUtils getBoolPref:kMGCommentMediaActionsPref] &&
        ![MGUtils getBoolPref:kMGCommentGIFTitlePref]) {
        return;
    }

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Class cls = NSClassFromString(@"IGCommentThreadViewController");
        SEL selector = @selector(collectionView:contextMenuConfigurationForItemAtIndexPath:point:);
        if (cls && class_getInstanceMethod(cls, selector)) {
            MSHookMessageEx(cls, selector, (IMP)MGCommentContextMenu, (IMP *)&MGOriginalCommentContextMenu);
        }
    });
}
