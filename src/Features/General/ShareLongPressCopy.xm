#import "MGStrings.h"
#import <objc/runtime.h>

#import "../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../Shared/Stories/MGStoryContext.h"
#import "../../Utils.h"
#import "../../App/MGPerfMeter.h"

static const void *kMGShareCopyLongPressAssocKey = &kMGShareCopyLongPressAssocKey;
static NSHashTable<UIGestureRecognizer *> *MGShareCopyLongPressRecognizers(void) {
    static NSHashTable<UIGestureRecognizer *> *recognizers;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        recognizers = [NSHashTable weakObjectsHashTable];
    });
    return recognizers;
}

static inline BOOL MGShareLongPressCopyEnabled(void) {
    return [MGUtils getBoolPref:@"general_hold_send_copy_link"];
}

static NSString *MGShareDebugViewName(UIView *view) {
    return view ? [NSString stringWithFormat:@"%@<%p>", NSStringFromClass(view.class), view] : @"nil";
}

static NSString *MGShareStringValue(id value) {
    NSString *string = MGStringFromValue(value);
    return string.length > 0 ? string : nil;
}

static NSString *MGShareStringForSelectorOrIvar(id object, NSString *name) {
    NSString *value = MGShareStringValue(MGObjectForSelector(object, name));
    if (value.length > 0)
        return value;

    value = MGShareStringValue(MGKVCObject(object, name));
    if (value.length > 0)
        return value;

    NSString *ivarName = [NSString stringWithFormat:@"_%@", name];
    return MGShareStringValue([MGUtils getIvarForObj:object name:ivarName.UTF8String]);
}

static NSString *MGShareURLPathForObject(id object) {
    NSString *className = NSStringFromClass([object class]).lowercaseString ?: @"";
    if ([className containsString:@"reel"] || [className containsString:@"clips"] || [className containsString:@"sundial"]) {
        return @"reel";
    }

    for (NSString *selectorName in @[ @"productType", @"mediaType", @"mediaSource", @"inventorySource" ]) {
        NSString *value = MGShareStringForSelectorOrIvar(object, selectorName).lowercaseString;
        if ([value containsString:@"reel"] || [value containsString:@"clips"]) {
            return @"reel";
        }
    }
    return @"p";
}

static NSURL *MGInstagramPostURLForCode(NSString *code, id object) {
    if (code.length == 0)
        return nil;
    NSString *path = MGShareURLPathForObject(object);
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/%@/%@/", path, code]];
}

static BOOL MGShareObjectCanExposeMediaPK(id object, NSString *selectorName) {
    if (!object || selectorName.length == 0)
        return NO;
    NSString *className = NSStringFromClass([object class]).lowercaseString ?: @"";
    if ([className containsString:@"user"] || [className containsString:@"session"] || [className containsString:@"account"])
        return NO;
    if ([selectorName isEqualToString:@"currentMediaPK"])
        return YES;
    if ([className containsString:@"media"] || [className containsString:@"feed"] || [className containsString:@"ufi"] ||
        [className containsString:@"reel"] || [className containsString:@"sundial"] || [className containsString:@"clips"] ||
        [className containsString:@"post"]) {
        return YES;
    }
    return NO;
}

static NSString *MGInstagramShortcodeForMediaPK(NSString *mediaPK) {
    return [MGUtils instagramShortcodeForMediaPK:mediaPK];
}

static NSURL *MGInstagramPostURLForMediaPK(NSString *mediaPK, id object, NSString *selectorName) {
    if (!MGShareObjectCanExposeMediaPK(object, selectorName))
        return nil;
    NSString *code = MGInstagramShortcodeForMediaPK(mediaPK);
    NSURL *url = MGInstagramPostURLForCode(code, object);
    if (url) {
        MGLog(@"General", @"[MartyGram ShareCopy] Using media PK fallback class=%@ selector=%@ mediaPK=%@ code=%@ url=%@",
               NSStringFromClass([object class]), selectorName, mediaPK, code, url.absoluteString);
    }
    return url;
}

static NSString *MGShareMediaIDFromObject(id object) {
    for (NSString *selectorName in @[ @"pk", @"id", @"mediaID", @"mediaId", @"mediaIdentifier" ]) {
        NSString *identifier = MGShareStringForSelectorOrIvar(object, selectorName);
        if (identifier.length > 0) {
            NSArray<NSString *> *parts = [identifier componentsSeparatedByString:@"_"];
            NSString *mediaID = parts.firstObject ?: identifier;
            return mediaID.length > 0 ? mediaID : identifier;
        }
    }
    return nil;
}

static NSURL *MGInstagramStoryURLForMedia(id media) {
    NSString *username = MGUsernameFromMediaObject(media);
    NSString *identifier = MGShareMediaIDFromObject(media);
    if (username.length == 0 || identifier.length == 0)
        return nil;

    NSString *encodedUsername = [username stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSString *encodedIdentifier = [identifier stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    if (encodedUsername.length == 0 || encodedIdentifier.length == 0)
        return nil;
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://www.instagram.com/stories/%@/%@/", encodedUsername, encodedIdentifier]];
}

static BOOL MGShareURLIsStoryURL(NSURL *url) {
    NSString *path = url.path.lowercaseString ?: @"";
    return [path containsString:@"/stories/"] || [path hasPrefix:@"/s/"];
}

static BOOL MGShareURLIsPostOrReelURL(NSURL *url) {
    NSString *path = url.path.lowercaseString ?: @"";
    return [path containsString:@"/p/"] || [path containsString:@"/reel/"] || [path containsString:@"/reels/"];
}

static BOOL MGShareObjectLooksStoryLike(id object) {
    if (!object)
        return NO;
    NSString *className = NSStringFromClass([object class]).lowercaseString ?: @"";
    if ([className containsString:@"story"])
        return YES;

    for (NSString *selectorName in @[ @"productType", @"mediaType", @"mediaSource", @"inventorySource", @"mediaSubtype" ]) {
        NSString *lower = MGShareStringForSelectorOrIvar(object, selectorName).lowercaseString;
        if ([lower containsString:@"story"])
            return YES;
    }
    return NO;
}

static BOOL MGShareViewGraphLooksStoryLike(UIView *view) {
    for (UIView *walker = view; walker; walker = walker.superview) {
        if (MGShareObjectLooksStoryLike(walker))
            return YES;

        id delegate = MGObjectForSelector(walker, @"delegate");
        if (MGShareObjectLooksStoryLike(delegate))
            return YES;

        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(walker.class, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || type[0] != '@')
                continue;
            id value = nil;
            @try {
                value = object_getIvar(walker, ivars[i]);
            } @catch (__unused NSException *exception) {
            }
            if (MGShareObjectLooksStoryLike(value)) {
                if (ivars)
                    free(ivars);
                return YES;
            }
        }
        if (ivars)
            free(ivars);
    }

    UIViewController *controller = [MGUtils nearestViewControllerForView:view];
    return MGShareObjectLooksStoryLike(controller);
}

static NSURL *MGShareCanonicalPostOrReelURLFromObjectAtDepth(id object, NSInteger depth) {
    if (!object || depth > 3)
        return nil;

    for (NSString *selectorName in @[ @"permalink", @"permaLink", @"shareURL", @"shareUrl", @"canonicalURL", @"canonicalUrl", @"permalinkURL", @"instagramURL", @"instagramUrl", @"webURL", @"webUrl", @"url" ]) {
        NSURL *url = MGURLFromValue(MGObjectForSelector(object, selectorName));
        if (!url)
            url = MGURLFromValue(MGKVCObject(object, selectorName));
        if (MGShareURLIsPostOrReelURL(url))
            return url;
    }

    for (NSString *selectorName in @[ @"code", @"shortCode", @"shortcode", @"mediaCode", @"mediaShortcode", @"shortCodeToken" ]) {
        if (MGShareObjectLooksStoryLike(object))
            break;
        NSString *code = MGShareStringForSelectorOrIvar(object, selectorName);
        NSURL *url = MGInstagramPostURLForCode(code, object);
        if (url)
            return url;
    }

    for (NSString *selectorName in @[ @"currentMediaPK", @"mediaPK", @"mediaPk", @"mediaID", @"mediaId", @"mediaIdentifier", @"pk" ]) {
        if (MGShareObjectLooksStoryLike(object))
            break;
        NSString *mediaPK = MGShareStringForSelectorOrIvar(object, selectorName);
        NSURL *url = MGInstagramPostURLForMediaPK(mediaPK, object, selectorName);
        if (url)
            return url;
    }

    for (NSString *selectorName in @[ @"media", @"post", @"story", @"storyItem", @"storyMedia", @"mediaItem", @"reelMediaItem", @"item", @"currentStoryItem", @"visualMessage", @"model" ]) {
        id nested = MGObjectForSelector(object, selectorName);
        if (!nested)
            nested = MGKVCObject(object, selectorName);
        NSURL *url = MGShareCanonicalPostOrReelURLFromObjectAtDepth(nested, depth + 1);
        if (url)
            return url;
    }

    return nil;
}

static NSURL *MGShareURLFromObjectAtDepth(id object, NSInteger depth) {
    if (!object || depth > 3)
        return nil;

    for (NSString *selectorName in @[ @"permalink", @"permaLink", @"shareURL", @"shareUrl", @"canonicalURL", @"canonicalUrl", @"permalinkURL", @"instagramURL", @"instagramUrl", @"webURL", @"webUrl", @"url" ]) {
        NSURL *url = MGURLFromValue(MGObjectForSelector(object, selectorName));
        if (url)
            return url;
        url = MGURLFromValue(MGKVCObject(object, selectorName));
        if (url)
            return url;
    }

    for (NSString *selectorName in @[ @"code", @"shortCode", @"shortcode", @"mediaCode", @"mediaShortcode", @"shortCodeToken" ]) {
        if (MGShareObjectLooksStoryLike(object))
            break;
        NSString *code = MGShareStringForSelectorOrIvar(object, selectorName);
        NSURL *url = MGInstagramPostURLForCode(code, object);
        if (url)
            return url;
    }

    for (NSString *selectorName in @[ @"currentMediaPK", @"mediaPK", @"mediaPk", @"mediaID", @"mediaId", @"mediaIdentifier", @"pk" ]) {
        if (MGShareObjectLooksStoryLike(object))
            break;
        NSString *mediaPK = MGShareStringForSelectorOrIvar(object, selectorName);
        NSURL *url = MGInstagramPostURLForMediaPK(mediaPK, object, selectorName);
        if (url)
            return url;
    }

    for (NSString *selectorName in @[ @"media", @"post", @"story", @"storyItem", @"storyMedia", @"mediaItem", @"reelMediaItem", @"item", @"currentStoryItem", @"visualMessage", @"model" ]) {
        id nested = MGObjectForSelector(object, selectorName);
        if (!nested)
            nested = MGKVCObject(object, selectorName);
        NSURL *url = MGShareURLFromObjectAtDepth(nested, depth + 1);
        if (url)
            return url;
    }

    return nil;
}

static id MGShareStorySectionControllerFromOverlay(UIView *overlayView) {
    NSArray<NSString *> *delegateSelectors = @[ @"mediaOverlayDelegate", @"retryDelegate", @"tappableOverlayDelegate", @"buttonDelegate" ];
    Class sectionControllerClass = MGStoryFullscreenSectionControllerClass();
    for (NSString *selectorName in delegateSelectors) {
        id delegate = MGObjectForSelector(overlayView, selectorName);
        if (!delegate)
            delegate = MGKVCObject(overlayView, selectorName);
        if (!delegate)
            continue;
        if (!sectionControllerClass || [delegate isKindOfClass:sectionControllerClass])
            return delegate;
    }
    return nil;
}

static id MGShareStoryMediaFromAnyObject(id object) {
    if (!object)
        return nil;
    for (NSString *selectorName in @[ @"media", @"mediaItem", @"storyItem", @"item", @"model" ]) {
        id candidate = MGObjectForSelector(object, selectorName);
        if (!candidate)
            candidate = MGKVCObject(object, selectorName);
        if (candidate && candidate != object)
            return candidate;
    }
    return object;
}

static id MGShareStoryMediaFromOverlay(UIView *overlayView) {
    if (!overlayView)
        return nil;

    id sectionController = MGShareStorySectionControllerFromOverlay(overlayView);
    UIViewController *viewerController = [MGUtils nearestViewControllerForView:overlayView];
    if (!sectionController) {
        sectionController = MGObjectForSelector(viewerController, @"currentSectionController");
        if (!sectionController)
            sectionController = MGKVCObject(viewerController, @"currentSectionController");
        if (!sectionController)
            sectionController = [MGUtils getIvarForObj:viewerController name:"_currentSectionController"];
    }

    for (id object in @[ sectionController ?: (id)NSNull.null, viewerController ?: (id)NSNull.null ]) {
        if (object == (id)NSNull.null)
            continue;
        for (NSString *selectorName in @[ @"currentStoryItem", @"currentItem", @"item" ]) {
            id media = MGObjectForSelector(object, selectorName);
            if (!media)
                media = MGKVCObject(object, selectorName);
            media = MGShareStoryMediaFromAnyObject(media);
            if (media)
                return media;
        }
    }
    return nil;
}

static NSURL *MGShareStoryURLFromOverlay(UIView *overlayView) {
    MGStoryContext *context = MGStoryContextFromOverlay(overlayView);
    id media = MGShareStoryMediaFromOverlay(overlayView);
    NSURL *canonicalURL = MGShareCanonicalPostOrReelURLFromObjectAtDepth(context.media ?: media, 0);
    if (canonicalURL)
        return canonicalURL;
    NSURL *sharedURL = MGStoryURLForContext(context);
    if (sharedURL)
        return sharedURL;
    NSURL *url = MGInstagramStoryURLForMedia(media);
    if (url)
        return url;
    return MGShareURLFromObjectAtDepth(media, 0);
}

static UIView *MGShareStoryOverlayAncestorForView(UIView *view) {
    for (UIView *walker = view; walker; walker = walker.superview) {
        if ([NSStringFromClass(walker.class) containsString:@"IGStoryFullscreenOverlayView"])
            return walker;
    }
    return nil;
}

// Story controls the viewer moves into a floating bar (the folded side-bar
// layout) live outside their overlay, so each one remembers the overlay that
// built it.
static NSMapTable<UIView *, UIView *> *MGShareDetachedStoryControlOverlays(void) {
    static NSMapTable<UIView *, UIView *> *table;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        table = [NSMapTable weakToWeakObjectsMapTable];
    });
    return table;
}

static UIView *MGShareStoryOverlayForView(UIView *view) {
    UIView *overlay = MGShareStoryOverlayAncestorForView(view);
    if (overlay)
        return overlay;

    for (UIView *walker = view; walker; walker = walker.superview) {
        UIView *owner = [MGShareDetachedStoryControlOverlays() objectForKey:walker];
        if (owner.window) {
            MGLog(@"General", @"[MartyGram ShareCopy] Using owning story overlay for bar control view=%@ overlay=%@", MGShareDebugViewName(view), MGShareDebugViewName(owner));
            return owner;
        }
    }

    UIView *activeOverlay = MGStoryActiveOverlay();
    if (!activeOverlay || !activeOverlay.window || activeOverlay.window != view.window)
        return nil;
    if (!MGShareViewGraphLooksStoryLike(view))
        return nil;

    MGLog(@"General", @"[MartyGram ShareCopy] Using active story overlay for detached story control view=%@ overlay=%@", MGShareDebugViewName(view), MGShareDebugViewName(activeOverlay));
    return activeOverlay;
}

static NSURL *MGShareURLFromViewHierarchy(UIView *view, BOOL canonicalOnly) {
    UIView *walker = view;
    for (NSInteger depth = 0; walker && depth < 24; depth++, walker = walker.superview) {
        NSURL *url = canonicalOnly ? MGShareCanonicalPostOrReelURLFromObjectAtDepth(walker, 0) : MGShareURLFromObjectAtDepth(walker, 0);
        if (url)
            return url;

        id delegate = MGObjectForSelector(walker, @"delegate");
        url = canonicalOnly ? MGShareCanonicalPostOrReelURLFromObjectAtDepth(delegate, 0) : MGShareURLFromObjectAtDepth(delegate, 0);
        if (url)
            return url;

        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(walker.class, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || type[0] != '@')
                continue;
            id value = nil;
            @try {
                value = object_getIvar(walker, ivars[i]);
            } @catch (__unused NSException *exception) {
            }
            url = canonicalOnly ? MGShareCanonicalPostOrReelURLFromObjectAtDepth(value, 0) : MGShareURLFromObjectAtDepth(value, 0);
            if (url) {
                if (ivars)
                    free(ivars);
                return url;
            }
        }
        if (ivars)
            free(ivars);
    }

    UIViewController *controller = [MGUtils nearestViewControllerForView:view];
    return canonicalOnly ? MGShareCanonicalPostOrReelURLFromObjectAtDepth(controller, 0) : MGShareURLFromObjectAtDepth(controller, 0);
}

static NSURL *MGShareURLFromView(UIView *view) {
    UIView *storyOverlay = MGShareStoryOverlayForView(view);
    MGLog(@"General", @"[MartyGram ShareCopy] Resolving link for view=%@ storyOverlay=%@", MGShareDebugViewName(view), MGShareDebugViewName(storyOverlay));

    if (storyOverlay) {
        NSURL *storyURL = MGShareStoryURLFromOverlay(storyOverlay);
        if (storyURL) {
            MGLog(@"General", @"[MartyGram ShareCopy] Using story-overlay URL: %@", storyURL.absoluteString);
            return storyURL;
        }
        MGLog(@"General", @"[MartyGram ShareCopy] Story overlay present but no story URL resolved");
    }

    NSURL *canonicalURL = MGShareURLFromViewHierarchy(view, YES);
    if (canonicalURL) {
        MGLog(@"General", @"[MartyGram ShareCopy] Using canonical post/reel URL: %@", canonicalURL.absoluteString);
        return canonicalURL;
    }

    NSURL *url = MGShareURLFromViewHierarchy(view, NO);
    if (url && storyOverlay == nil && MGShareURLIsStoryURL(url)) {
        MGLog(@"General", @"[MartyGram ShareCopy] Rejected story URL outside story overlay: %@", url.absoluteString);
        return nil;
    }
    if (url) {
        MGLog(@"General", @"[MartyGram ShareCopy] Using generic hierarchy URL: %@", url.absoluteString);
    } else {
        MGLog(@"General", @"[MartyGram ShareCopy] No URL resolved for view=%@", MGShareDebugViewName(view));
    }
    return url;
}

static NSString *MGCopiedShareLinkTitleForURL(NSURL *url) {
    NSString *path = url.path.lowercaseString ?: @"";
    if (MGShareURLIsStoryURL(url))
        return MGL(@"GENERAL_SHARE_LONG_PRESS_COPY_COPIED_STORY_LINK_TEXT");
    if ([path containsString:@"/reel/"] || [path containsString:@"/reels/"])
        return MGL(@"GENERAL_SHARE_LONG_PRESS_COPY_COPIED_REEL_LINK_TEXT");
    if ([path containsString:@"/p/"])
        return MGL(@"GENERAL_SHARE_LONG_PRESS_COPY_COPIED_POST_LINK_TEXT");
    return MGL(@"GENERAL_SHARE_LONG_PRESS_COPY_COPIED_LINK_TEXT");
}

static void MGCopyShareURLForView(UIView *view) {
    if (!MGShareLongPressCopyEnabled())
        return;
    NSURL *url = MGShareURLFromView(view);
    if ([MGUtils getBoolPref:@"general_strip_share_link_tracking"]) {
        NSURL *sanitized = [MGUtils sanitizedInstagramShareURL:url];
        if (sanitized && ![sanitized.absoluteString isEqualToString:url.absoluteString]) {
            MGLog(@"General", @"[MartyGram ShareCopy] Sanitized URL from %@ to %@", url.absoluteString, sanitized.absoluteString);
        }
        url = sanitized ?: url;
    }
    if (url.absoluteString.length == 0) {
        MGLog(@"General", @"[MartyGram ShareCopy] Copy failed: no link found for view=%@", MGShareDebugViewName(view));
        MGNotify(kMGNotificationShareLongPressCopyLink, MGL(@"GENERAL_SHARE_LONG_PRESS_COPY_NO_LINK_FOUND_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return;
    }
    UIPasteboard.generalPasteboard.string = url.absoluteString;
    MGLog(@"General", @"[MartyGram ShareCopy] Copied URL title=\"%@\" url=%@", MGCopiedShareLinkTitleForURL(url), url.absoluteString);
    MGNotify(kMGNotificationShareLongPressCopyLink, MGCopiedShareLinkTitleForURL(url), nil, @"copy_filled", MGNotificationToneSuccess);
}

static void MGUpdateShareLongPressRecognizerStates(void) {
    BOOL enabled = MGShareLongPressCopyEnabled();
    for (UIGestureRecognizer *gesture in MGShareCopyLongPressRecognizers()) {
        gesture.enabled = enabled;
    }
}

static BOOL MGShareViewLooksLikeSendControl(UIView *view) {
    // accessibilityIdentifier, the tap target-action, and the icon asset name are
    // all code symbols (not localized) — check them first. accessibilityLabel is
    // localized, so it's only a last resort. (The old code did `label ?: identifier`,
    // which preferred the localized label and broke detection on non-English.)
    NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
    if ([identifier containsString:@"send"] || [identifier containsString:@"share"] ||
        [identifier containsString:@"paper"] || [identifier containsString:@"airplane"] ||
        [identifier containsString:@"direct"]) {
        return YES;
    }

    if ([view isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)view;
        if ([MGUtils control:control hasTapActionContaining:@"send"] ||
            [MGUtils control:control
                hasTapActionContaining:@"share"]) {
            return YES;
        }
    }

    if ([view isKindOfClass:UIButton.class]) {
        NSString *iconName = [MGUtils igImageNameForImage:((UIButton *)view).currentImage].lowercaseString;
        if ([iconName containsString:@"send"] || [iconName containsString:@"paper_plane"] ||
            [iconName containsString:@"paperplane"] || [iconName containsString:@"direct_share"]) {
            return YES;
        }
    }

    // Localized last resort (English only).
    NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
    return ([label containsString:@"send"] || [label containsString:@"share"]);
}

static NSArray<UIView *> *MGShareCandidateSubviews(UIView *root, NSInteger maxDepth) {
    if (!root || maxDepth < 0)
        return @[];
    NSMutableArray<UIView *> *matches = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *queue = [NSMutableArray arrayWithObject:@{@"view" : root,
                                                                              @"depth" : @0}];
    while (queue.count > 0) {
        NSDictionary *entry = queue.firstObject;
        [queue removeObjectAtIndex:0];
        UIView *view = entry[@"view"];
        NSInteger depth = [entry[@"depth"] integerValue];
        if (view != root && view.userInteractionEnabled && MGShareViewLooksLikeSendControl(view)) {
            // Outermost match only. The send glyph and label inside a matched
            // control must stay untouched, or they start swallowing its taps.
            [matches addObject:view];
            continue;
        }
        if (depth >= maxDepth)
            continue;
        for (UIView *subview in view.subviews) {
            [queue addObject:@{@"view" : subview,
                               @"depth" : @(depth + 1)}];
        }
    }
    return matches;
}

static UIView *MGShareViewForSelectorOrIvar(id container, NSString *name) {
    id candidate = MGObjectForSelector(container, name);
    if (![candidate isKindOfClass:[UIView class]]) {
        NSString *ivarName = [NSString stringWithFormat:@"_%@", name];
        candidate = [MGUtils getIvarForObj:container name:ivarName.UTF8String];
    }
    return [candidate isKindOfClass:[UIView class]] ? (UIView *)candidate : nil;
}

static void MGInstallShareLongPressOnView(UIView *view) {
    if (!view)
        return;
    UIGestureRecognizer *existingRecognizer = objc_getAssociatedObject(view, kMGShareCopyLongPressAssocKey);
    if (existingRecognizer) {
        existingRecognizer.enabled = MGShareLongPressCopyEnabled();
        [MGShareCopyLongPressRecognizers() addObject:existingRecognizer];
        return;
    }
    // Never force userInteractionEnabled: enabling it on a decorative subview of
    // the send button makes that subview the hit-test target and the button's
    // center stops receiving taps, even with the recognizer disabled.
    if (!view.userInteractionEnabled)
        return;
    UILongPressGestureRecognizer *gesture = [[UILongPressGestureRecognizer alloc] initWithTarget:view action:@selector(mg_copyShareLinkLongPressed:)];
    gesture.minimumPressDuration = 0.3;
    gesture.cancelsTouchesInView = YES;
    // Delaying touches holds the button's tap back until the long press fails,
    // which drops quick taps on the send button.
    gesture.delaysTouchesBegan = NO;
    gesture.delaysTouchesEnded = NO;
    gesture.enabled = MGShareLongPressCopyEnabled();
    for (UIGestureRecognizer *existing in view.gestureRecognizers.copy) {
        if ([existing isKindOfClass:UILongPressGestureRecognizer.class] && existing != gesture) {
            [existing requireGestureRecognizerToFail:gesture];
        }
    }
    [view addGestureRecognizer:gesture];
    objc_setAssociatedObject(view, kMGShareCopyLongPressAssocKey, gesture, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [MGShareCopyLongPressRecognizers() addObject:gesture];
}

static void MGInstallShareLongPressOnNativeRecognizerHosts(UIView *view, UIView *container) {
    for (UIView *walker = view.superview; walker && walker != container.superview; walker = walker.superview) {
        BOOL hasNativeLongPress = NO;
        for (UIGestureRecognizer *gesture in walker.gestureRecognizers) {
            if ([gesture isKindOfClass:UILongPressGestureRecognizer.class] &&
                !objc_getAssociatedObject(gesture, kMGShareCopyLongPressAssocKey)) {
                hasNativeLongPress = YES;
                break;
            }
        }
        if (hasNativeLongPress) {
            MGInstallShareLongPressOnView(walker);
        }
        if (walker == container)
            break;
    }
}

static void MGInstallShareLongPressInContainer(UIView *container, NSArray<NSString *> *preferredNames, BOOL includeNativeHosts) {
    if (!container)
        return;
    for (NSString *name in preferredNames) {
        UIView *view = MGShareViewForSelectorOrIvar(container, name);
        if (view) {
            MGInstallShareLongPressOnView(view);
            if (includeNativeHosts)
                MGInstallShareLongPressOnNativeRecognizerHosts(view, container);
        }
    }
    for (UIView *candidate in MGShareCandidateSubviews(container, 4)) {
        MGInstallShareLongPressOnView(candidate);
        if (includeNativeHosts)
            MGInstallShareLongPressOnNativeRecognizerHosts(candidate, container);
    }
}

// The folded side-bar layout gives the story viewer a second send button that
// lives in the window's floating bar, not in the overlay's footer. The overlay
// vends those buttons as bar items, so attach the long press as they are vended.
static id (*orig_MGShareStoryBarItems)(UIView *, SEL);
static id hook_MGShareStoryBarItems(UIView *self, SEL _cmd) {
    id items = orig_MGShareStoryBarItems(self, _cmd);
    if (![items isKindOfClass:NSArray.class])
        return items;
    for (id item in (NSArray *)items) {
        if (![item isKindOfClass:UIBarButtonItem.class])
            continue;
        UIView *customView = ((UIBarButtonItem *)item).customView;
        if (!customView)
            continue;
        for (UIView *candidate in MGShareCandidateSubviews(customView, 3)) {
            [MGShareDetachedStoryControlOverlays() setObject:self forKey:candidate];
            MGInstallShareLongPressOnView(candidate);
        }
    }
    return items;
}

%group MGShareLongPressCopyHooks

%hook UIView
%new - (void)mg_copyShareLinkLongPressed:(UILongPressGestureRecognizer *)gesture {
if (gesture.state != UIGestureRecognizerStateBegan)
    return;
MGCopyShareURLForView((UIView *)self);
}
%end

%hook IGUFIButtonBarView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ShareLongPressCopy.layoutSubviews");
    MGInstallShareLongPressInContainer((UIView *)self, @[ @"sendButton", @"shareButton", @"reshareButton" ], YES);
}
%end

%hook IGUFIInteractionCountsView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ShareLongPressCopy.layoutSubviews2");
    MGInstallShareLongPressInContainer((UIView *)self, @[ @"sendButton", @"shareButton", @"reshareButton" ], YES);
}
%end

%hook IGSundialViewerVerticalUFI
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ShareLongPressCopy.layoutSubviews3");
    MGInstallShareLongPressInContainer((UIView *)self, @[ @"sendButton", @"shareButton", @"reshareButton" ], YES);
}
%end

%hook IGStoryFullscreenOverlayView
- (void)layoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ShareLongPressCopy.layoutSubviews4");
    MGStorySetActiveOverlay((UIView *)self);
    MGInstallShareLongPressInContainer((UIView *)self, @[ @"sendButton", @"shareButton", @"reshareButton" ], NO);
}
%end

%hook IGDirectVisualMessageViewerController
- (void)viewDidLayoutSubviews {
    %orig;
    MG_PERF_SCOPE(@"ShareLongPressCopy.viewDidLayoutSubviews");
    MGInstallShareLongPressInContainer(((UIViewController *)self).view, @[ @"sendButton", @"shareButton" ], NO);
}
%end

%end

extern "C" void MGInstallShareLongPressCopyHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        %init(MGShareLongPressCopyHooks, IGSundialViewerVerticalUFI = MGReelsVerticalUFIClass());
        Class overlayClass = objc_getClass("IGStoryFullscreenOverlayView");
        SEL barItemsSelector = NSSelectorFromString(@"foldedDuoVerticalBarItems");
        if (overlayClass && class_getInstanceMethod(overlayClass, barItemsSelector))
            MSHookMessageEx(overlayClass, barItemsSelector, (IMP)hook_MGShareStoryBarItems, (IMP *)&orig_MGShareStoryBarItems);
        [[NSNotificationCenter defaultCenter] addObserverForName:NSUserDefaultsDidChangeNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(__unused NSNotification *notification) {
                                                          dispatch_async(dispatch_get_main_queue(), ^{
                                                              MGUpdateShareLongPressRecognizerStates();
                                                          });
                                                      }];
    });
}
