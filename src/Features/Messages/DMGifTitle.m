#import "MGStrings.h"
#import "DMGifTitle.h"

#import <UIKit/UIKit.h>
#import <objc/message.h>

#import "../../AssetUtils.h"
#import "../../Shared/Giphy/MGGiphyMetadata.h"
#import "../../Shared/Messages/MGDirectMenuElement.h"
#import "../../Shared/Messages/MGDirectReflection.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"

/// Direct's menu view model carries the Giphy id but no title, so this pref is
/// itself the consent for the giphy.com lookup — it does not defer to the
/// comments toggle.
static NSString *const kMGDMGifTitlePref = @"msgs_gif_title";

static NSString *MGDMGifTitlePlaceholder(void) {
    return MGL(@"MESSAGES_GIF_TITLE_LOOKUP_PLACEHOLDER");
}
/// The placeholder row carries a subtitle purely so the label exists to be
/// filled with the channel later — a row built without one has no second line
/// to patch, which would force the author inline where it just truncates.
static NSString *MGDMGifTitleSubtitlePlaceholder(void) {
    return MGL(@"MESSAGES_GIF_TITLE_TAP_TO_COPY_SUBTITLE");
}

static id sMGDMGifTitleMenuViewModel = nil;
/// Menus opened for the current long-press, held weakly so a dismissed menu
/// drops out on its own.
static NSHashTable *sMGDMGifTitleMenuViews = nil;
static BOOL sMGDMGifTitlePatchPending = NO;

BOOL MGDMGifTitleEnabled(void) {
    return [MGUtils getBoolPref:kMGDMGifTitlePref];
}

void MGDMGifTitleNoteMenuViewModel(id viewModel) {
    BOOL enabled = MGDMGifTitleEnabled();
    sMGDMGifTitleMenuViewModel = enabled ? viewModel : nil;

    // A new long-press: forget the previous menu's views and placeholder state.
    sMGDMGifTitlePatchPending = NO;
    if (!sMGDMGifTitleMenuViews)
        sMGDMGifTitleMenuViews = [NSHashTable weakObjectsHashTable];
    [sMGDMGifTitleMenuViews removeAllObjects];

    // IG builds the menu more than once per long-press, so the record cannot be
    // consumed by the first build. It stays valid for the rest of this runloop
    // turn — the synchronous menu construction — and no longer, so an unrelated
    // menu opened later never picks up a stale message.
    dispatch_async(dispatch_get_main_queue(), ^{
        sMGDMGifTitleMenuViewModel = nil;
    });
}

#pragma mark - Model access

static NSString *MGDMGifTitleTrimmedString(id object, NSString *selectorName) {
    NSString *value = MGDirectStringValue(MGDirectValueForSelectorNamed(object, selectorName));
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

/// Two different shapes reach this code.
///
/// The long-press menu is handed an `IGDirectAnimatedMediaMessageViewModel`,
/// whose `mediaModel` (`IGDirectAnimatedMediaViewModel`) carries the Giphy id as
/// `pk` and the channel as `creatorUsername`, but **no title** — that path has
/// to resolve the name over the network like comments do.
///
/// `IGGiphyGIFModel` (reachable as `giphyModel` on the message content model)
/// does carry `title`, so it is preferred wherever it is actually available.
static void MGDMGifTitleReadModel(id viewModel,
                                   NSString **outTitle,
                                   NSString **outAuthor,
                                   NSString **outIdentifier) {
    id giphyModel = MGDirectValueForSelectorNamed(viewModel, @"giphyModel");
    if (!giphyModel) {
        for (NSString *name in @[ @"content", @"animatedMedia", @"media", @"message", @"messageContent" ]) {
            id container = MGDirectValueForSelectorNamed(viewModel, name);
            giphyModel = MGDirectValueForSelectorNamed(container, @"giphyModel");
            if (giphyModel)
                break;
        }
    }

    NSString *title = MGDMGifTitleTrimmedString(giphyModel, @"title");
    NSString *author = MGDMGifTitleTrimmedString(giphyModel, @"verifiedUsername");
    NSString *identifier = MGDMGifTitleTrimmedString(giphyModel, @"identifier");

    id mediaModel = MGDirectValueForSelectorNamed(viewModel, @"mediaModel");
    if (mediaModel) {
        if (identifier.length == 0)
            identifier = MGDMGifTitleTrimmedString(mediaModel, @"pk");
        if (author.length == 0)
            author = MGDMGifTitleTrimmedString(mediaModel, @"creatorUsername");
    }

    *outTitle = title;
    *outAuthor = author;
    *outIdentifier = identifier;
}

#pragma mark - Rows

static UIImage *MGDMGifTitleIcon(void) {
    return [MGAssetUtils instagramIconNamed:@"info" pointSize:24.0];
}

static void MGDMGifTitleCopy(NSString *title) {
    UIPasteboard.generalPasteboard.string = title;
    MGNotify(kMGNotificationCopyGIFTitle, MGL(@"FEED_COMMENT_ACTIONS_GIF_TITLE_COPIED_TITLE"), nil, @"copy_filled", MGNotificationToneSuccess);
}

/// Row that displays a known title; tapping copies it.
static id MGDMGifTitleRow(id templateElement, MGGiphyMetadata *metadata) {
    NSString *subtitle = metadata.author.length > 0
                             ? [NSString stringWithFormat:@"by %@", metadata.author]
                             : nil;
    NSString *title = metadata.title;
    return MGDirectPrismMenuElementWithSubtitle(templateElement, title, subtitle, MGDMGifTitleIcon(), ^{
        MGDMGifTitleCopy(title);
    });
}

#pragma mark - Filling in the placeholder row

/// Rewrites every label still showing `from` in the menus opened for the current
/// long-press. IG bakes a row's text in at build time, but nothing stops the
/// label from being updated while the menu is on screen.
static void MGDMGifTitlePatchLabels(UIView *view, NSString *from, NSString *to) {
    if (![view isKindOfClass:UIView.class])
        return;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        if ([label.text isEqualToString:from]) {
            // Keep IG's styling: replacing `text` on an attributed label would
            // drop its font and colour.
            NSAttributedString *attributed = label.attributedText;
            if (attributed.length > 0) {
                NSDictionary *attributes = [attributed attributesAtIndex:0 effectiveRange:NULL];
                label.attributedText = [[NSAttributedString alloc] initWithString:to attributes:attributes];
            } else {
                label.text = to;
            }
            [label invalidateIntrinsicContentSize];
            [label.superview setNeedsLayout];
        }
        return;
    }
    for (UIView *subview in view.subviews) {
        MGDMGifTitlePatchLabels(subview, from, to);
    }
}

static void MGDMGifTitleFillPlaceholder(NSString *title, NSString *subtitle) {
    for (UIView *view in sMGDMGifTitleMenuViews) {
        MGDMGifTitlePatchLabels(view, MGDMGifTitlePlaceholder(), title);
        if (subtitle.length > 0)
            MGDMGifTitlePatchLabels(view, MGDMGifTitleSubtitlePlaceholder(), subtitle);
    }
}

void MGDMGifTitleRegisterMenuView(id menuView) {
    if (!sMGDMGifTitlePatchPending || ![menuView isKindOfClass:UIView.class])
        return;
    [sMGDMGifTitleMenuViews addObject:menuView];
}

/// Row shown while the lookup is in flight. Its text is replaced with the real
/// title as soon as the answer arrives, so the first long-press ends up showing
/// the name too; tapping copies whatever has resolved by then.
static id MGDMGifTitleLookupRow(id templateElement, NSString *identifier) {
    return MGDirectPrismMenuElementWithSubtitle(templateElement, MGDMGifTitlePlaceholder(), MGDMGifTitleSubtitlePlaceholder(), MGDMGifTitleIcon(), ^{
        [MGGiphyMetadataResolver resolveMetadataForGifMediaId:identifier
                                                    completion:^(MGGiphyMetadata *metadata) {
                                                        if (!metadata) {
                                                            MGNotify(kMGNotificationCopyGIFTitle, MGL(@"MESSAGES_DMGIF_TITLE_GIF_TITLE_UNAVAILABLE_TITLE"), nil, @"info", MGNotificationToneError);
                                                            return;
                                                        }
                                                        MGDMGifTitleCopy(metadata.title);
                                                    }];
    });
}

NSArray *MGDMGifTitleElementsForMenu(NSArray *elements) {
    id viewModel = sMGDMGifTitleMenuViewModel;
    id templateElement = elements.firstObject;

    if (!viewModel || !templateElement || !MGDMGifTitleEnabled())
        return @[];

    // IG re-inits the menu with the array we already added to; without this the
    // row lands twice.
    if (MGDirectMenuContainsMartyGramRow(elements))
        return @[];

    NSString *title = nil;
    NSString *author = nil;
    NSString *identifier = nil;
    MGDMGifTitleReadModel(viewModel, &title, &author, &identifier);

    MGGiphyMetadata *local = [MGGiphyMetadata metadataWithTitle:title author:author];
    if (local) {
        id row = MGDMGifTitleRow(templateElement, local);
        return row ? @[ row ] : @[];
    }

    if (identifier.length == 0)
        return @[];

    // A warm cache means an earlier long-press already resolved this GIF, so show
    // the real title instead of asking for it again.
    MGGiphyMetadata *cached = [MGGiphyMetadataResolver cachedMetadataForGifMediaId:identifier];
    if (cached) {
        id row = MGDMGifTitleRow(templateElement, cached);
        return row ? @[ row ] : @[];
    }

    id row = MGDMGifTitleLookupRow(templateElement, identifier);
    if (!row)
        return @[];

    // The menu is on screen long before the answer arrives, so resolve now and
    // rewrite the placeholder in place when it lands.
    sMGDMGifTitlePatchPending = YES;
    [MGGiphyMetadataResolver resolveMetadataForGifMediaId:identifier completion:^(MGGiphyMetadata *metadata) {
        NSString *filledTitle = metadata.title ?: MGL(@"FEED_COMMENT_ACTIONS_TITLE_UNAVAILABLE_TITLE");
        NSString *filledSubtitle = metadata.author.length > 0
                                       ? [NSString stringWithFormat:@"by %@", metadata.author]
                                       : nil;
        MGDMGifTitleFillPlaceholder(filledTitle, filledSubtitle);
    }];

    return @[ row ];
}
