#import "MGDirectAudioResolver.h"
#import "MGStrings.h"

#import <objc/message.h>
#import <objc/runtime.h>

#import "../../Utils.h"
#import "../Audio/MGAudioDownloadCoordinator.h"
#import "../Gallery/MGGallerySaveMetadata.h"
#import "../UI/MGIGAlertPresenter.h"
#import "../UI/MGNotificationCenter.h"
#import "MGDirectReflection.h"

static id MGDirectAudioCandidateObject(UIView *view);

static BOOL MGDirectAudioUsernameLooksUsable(NSString *username) {
    if (username.length == 0)
        return NO;
    NSString *lower = username.lowercaseString;
    if ([lower isEqualToString:@"direct"] || [lower isEqualToString:@"audio"] || [lower isEqualToString:@"media"])
        return NO;
    if ([lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"] || [lower hasPrefix:@"instagram://"])
        return NO;
    if ([username rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound)
        return NO;
    if (username.length > 30)
        return NO;
    return YES;
}

static NSString *MGDirectAudioStringForNames(id object, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSString *string = MGDirectStringValue(MGDirectValueForSelectorNamed(object, name));
        if (!string)
            string = MGDirectStringValue(MGDirectValueForKey(object, name));
        if (MGDirectAudioUsernameLooksUsable(string))
            return string;
    }
    return nil;
}

static BOOL MGDirectAudioStringMatchesPK(NSString *string, NSString *pk) {
    if (string.length == 0 || pk.length == 0)
        return NO;
    return [string isEqualToString:pk];
}

static NSString *MGDirectAudioPKForNames(id object, NSArray<NSString *> *names) {
    for (NSString *name in names) {
        NSString *string = MGDirectStringValue(MGDirectValueForSelectorNamed(object, name));
        if (!string)
            string = MGDirectStringValue(MGDirectValueForKey(object, name));
        if (string.length > 0)
            return string;
    }
    return nil;
}

static BOOL MGDirectAudioShouldTraverseForUsername(id object) {
    if (!object)
        return NO;
    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSURL.class] ||
        [object isKindOfClass:NSData.class] ||
        [object isKindOfClass:UIImage.class] ||
        [object isKindOfClass:UIView.class] ||
        [object isKindOfClass:UIViewController.class]) {
        return NO;
    }
    NSString *name = NSStringFromClass([object class]);
    return [name containsString:@"Direct"] ||
           [name containsString:@"Message"] ||
           [name containsString:@"Sender"] ||
           [name containsString:@"User"] ||
           [name containsString:@"Participant"] ||
           [name containsString:@"GraphQL"] ||
           [name containsString:@"GQL"] ||
           [name containsString:@"Model"];
}

static NSString *MGDirectAudioSenderPKFromObject(id object, NSMutableSet<NSValue *> *visited, NSUInteger depth) {
    if (!object || depth > 5)
        return nil;
    if ([object isKindOfClass:NSDictionary.class]) {
        NSString *direct = MGDirectAudioPKForNames(object, @[ @"senderPk", @"senderPK", @"senderId", @"senderID", @"messageSenderId", @"messageSenderID" ]);
        if (direct)
            return direct;
        for (NSString *key in @[ @"messageMetadata", @"metadata", @"messageCellViewModel", @"viewModel", @"message", @"item" ]) {
            NSString *pk = MGDirectAudioSenderPKFromObject([(NSDictionary *)object objectForKey:key], visited, depth + 1);
            if (pk)
                return pk;
        }
        return nil;
    }
    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class])
        return nil;

    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    NSString *direct = MGDirectAudioPKForNames(object, @[ @"senderPk", @"senderPK", @"senderId", @"senderID", @"messageSenderId", @"messageSenderID" ]);
    if (direct)
        return direct;

    for (NSString *name in @[ @"messageMetadata", @"metadata", @"messageCellViewModel", @"viewModel", @"message", @"item" ]) {
        id nested = MGDirectValueForSelectorNamed(object, name) ?: MGDirectValueForKey(object, name);
        if (nested && nested != object) {
            NSString *pk = MGDirectAudioSenderPKFromObject(nested, visited, depth + 1);
            if (pk)
                return pk;
        }
    }
    return nil;
}

static BOOL MGDirectAudioObjectMatchesPK(id object, NSString *pk) {
    NSString *objectPK = MGDirectAudioPKForNames(object, @[ @"pk", @"PK", @"userPk", @"userPK", @"userId", @"userID", @"id", @"identifier" ]);
    return MGDirectAudioStringMatchesPK(objectPK, pk);
}

static NSString *MGDirectAudioUsernameForPKFromObject(id object, NSString *pk, NSMutableSet<NSValue *> *visited, NSUInteger depth) {
    if (!object || pk.length == 0 || depth > 7)
        return nil;

    if ([object isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)object;
        id keyedValue = [dict objectForKey:pk];
        NSString *username = MGDirectAudioUsernameForPKFromObject(keyedValue, pk, visited, depth + 1);
        if (username)
            return username;

        NSString *dictPK = MGDirectAudioPKForNames(dict, @[ @"pk", @"PK", @"userPk", @"userPK", @"userId", @"userID", @"id", @"identifier" ]);
        if (MGDirectAudioStringMatchesPK(dictPK, pk)) {
            NSString *direct = MGDirectAudioStringForNames(dict, @[ @"username", @"userName", @"profileUsername", @"displayUsername" ]);
            if (direct)
                return direct;
        }

        for (NSString *key in @[ @"sender", @"senderUser", @"user", @"author", @"owner", @"participant", @"profile", @"threadUsers", @"users", @"participants", @"userMap" ]) {
            username = MGDirectAudioUsernameForPKFromObject([dict objectForKey:key], pk, visited, depth + 1);
            if (username)
                return username;
        }
        for (id value in dict.allValues) {
            username = MGDirectAudioUsernameForPKFromObject(value, pk, visited, depth + 1);
            if (username)
                return username;
        }
        return nil;
    }

    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class]) {
        for (id value in object) {
            NSString *username = MGDirectAudioUsernameForPKFromObject(value, pk, visited, depth + 1);
            if (username)
                return username;
        }
        return nil;
    }

    if ([object isKindOfClass:NSString.class] ||
        [object isKindOfClass:NSNumber.class] ||
        [object isKindOfClass:NSDate.class] ||
        [object isKindOfClass:NSURL.class] ||
        [object isKindOfClass:NSData.class] ||
        [object isKindOfClass:UIImage.class]) {
        return nil;
    }

    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    if (MGDirectAudioObjectMatchesPK(object, pk)) {
        NSString *direct = MGDirectAudioStringForNames(object, @[ @"username", @"userName", @"profileUsername", @"displayUsername" ]);
        if (direct)
            return direct;
    }

    for (NSString *name in @[
             @"sender", @"senderUser", @"senderInfo", @"senderViewModel", @"messageSender",
             @"threadMessageSenderViewModel", @"messageSenderViewModel", @"user", @"author",
             @"owner", @"participant", @"profile", @"threadUsers", @"users", @"participants",
             @"userMap", @"message", @"messageMetadata", @"metadata", @"viewModel",
             @"messageViewModel", @"audioMessageViewModel", @"messageCellViewModel", @"model", @"item"
         ]) {
        id nested = MGDirectValueForSelectorNamed(object, name) ?: MGDirectValueForKey(object, name);
        if (nested && nested != object) {
            NSString *username = MGDirectAudioUsernameForPKFromObject(nested, pk, visited, depth + 1);
            if (username)
                return username;
        }
    }

    if (!MGDirectAudioShouldTraverseForUsername(object))
        return nil;
    for (Class cls = [object class]; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            Ivar ivar = ivars[i];
            const char *encoding = ivar_getTypeEncoding(ivar);
            if (!encoding || encoding[0] != '@')
                continue;
            const char *name = ivar_getName(ivar);
            NSString *ivarName = name ? [NSString stringWithUTF8String:name] : @"";
            NSString *lower = ivarName.lowercaseString;
            BOOL priority = [lower containsString:@"sender"] || [lower containsString:@"user"] || [lower containsString:@"participant"] || [lower containsString:@"message"] || [lower containsString:@"metadata"];
            if (!priority && depth > 3)
                continue;
            id value = nil;
            @try {
                value = object_getIvar(object, ivar);
            } @catch (__unused NSException *exception) {
                value = nil;
            }
            NSString *username = MGDirectAudioUsernameForPKFromObject(value, pk, visited, depth + 1);
            if (username) {
                free(ivars);
                return username;
            }
        }
        free(ivars);
    }
    return nil;
}

static NSString *MGDirectAudioUsernameFromObject(id object, NSMutableSet<NSValue *> *visited, NSUInteger depth) {
    if (!object || depth > 6)
        return nil;
    if ([object isKindOfClass:NSDictionary.class]) {
        NSString *direct = MGDirectAudioStringForNames(object, @[ @"username", @"userName", @"senderUsername", @"senderUserName", @"sender_name" ]);
        if (direct)
            return direct;
        for (NSString *key in @[ @"sender", @"senderUser", @"user", @"author", @"owner", @"participant", @"profile", @"message", @"viewModel", @"messageMetadata" ]) {
            id nested = [(NSDictionary *)object objectForKey:key];
            NSString *username = MGDirectAudioUsernameFromObject(nested, visited, depth + 1);
            if (username)
                return username;
        }
        for (id value in [(NSDictionary *)object allValues]) {
            NSString *username = MGDirectAudioUsernameFromObject(value, visited, depth + 1);
            if (username)
                return username;
        }
        return nil;
    }
    if ([object isKindOfClass:NSArray.class] || [object isKindOfClass:NSSet.class]) {
        for (id value in object) {
            NSString *username = MGDirectAudioUsernameFromObject(value, visited, depth + 1);
            if (username)
                return username;
        }
        return nil;
    }

    NSValue *identity = [NSValue valueWithNonretainedObject:object];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];

    NSString *direct = MGDirectAudioStringForNames(object, @[
        @"username", @"userName", @"senderUsername", @"senderUserName",
        @"senderName", @"senderDisplayName", @"displayUsername", @"profileUsername"
    ]);
    if (direct)
        return direct;

    for (NSString *name in @[
             @"sender", @"senderUser", @"senderInfo", @"senderViewModel", @"messageSender",
             @"threadMessageSenderViewModel", @"messageSenderViewModel", @"user", @"author",
             @"owner", @"participant", @"profile", @"message", @"messageMetadata", @"viewModel",
             @"messageViewModel", @"audioMessageViewModel", @"model", @"item"
         ]) {
        id nested = MGDirectValueForSelectorNamed(object, name) ?: MGDirectValueForKey(object, name);
        if (nested && nested != object) {
            NSString *username = MGDirectAudioUsernameFromObject(nested, visited, depth + 1);
            if (username)
                return username;
        }
    }

    if (!MGDirectAudioShouldTraverseForUsername(object))
        return nil;
    for (Class cls = [object class]; cls && cls != NSObject.class; cls = class_getSuperclass(cls)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            Ivar ivar = ivars[i];
            const char *encoding = ivar_getTypeEncoding(ivar);
            if (!encoding || encoding[0] != '@')
                continue;
            const char *name = ivar_getName(ivar);
            NSString *ivarName = name ? [NSString stringWithUTF8String:name] : @"";
            NSString *lower = ivarName.lowercaseString;
            BOOL priority = [lower containsString:@"sender"] || [lower containsString:@"user"] || [lower containsString:@"participant"] || [lower containsString:@"message"];
            if (!priority && depth > 2)
                continue;
            id value = nil;
            @try {
                value = object_getIvar(object, ivar);
            } @catch (__unused NSException *exception) {
                value = nil;
            }
            NSString *username = MGDirectAudioUsernameFromObject(value, visited, depth + 1);
            if (username) {
                free(ivars);
                return username;
            }
        }
        free(ivars);
    }
    return nil;
}

NSString *MGDirectAudioResolvedUsername(id object) {
    NSString *username = MGDirectAudioUsernameFromObject(object, [NSMutableSet set], 0);
    if (username)
        return username;

    NSString *senderPK = MGDirectAudioSenderPKFromObject(object, [NSMutableSet set], 0);
    if (!senderPK)
        return nil;
    return MGDirectAudioUsernameForPKFromObject(object, senderPK, [NSMutableSet set], 0);
}

static NSString *MGDirectAudioResolvedUsernameNearView(UIView *view, id primaryObject) {
    NSString *username = MGDirectAudioResolvedUsername(primaryObject);
    if (username)
        return username;

    NSString *senderPK = MGDirectAudioSenderPKFromObject(primaryObject, [NSMutableSet set], 0);
    for (UIView *candidateView = view; candidateView && candidateView != candidateView.window; candidateView = candidateView.superview) {
        id candidateObject = MGDirectAudioCandidateObject(candidateView);
        username = MGDirectAudioResolvedUsername(candidateObject);
        if (username)
            return username;

        if (senderPK.length > 0) {
            username = MGDirectAudioUsernameForPKFromObject(candidateObject, senderPK, [NSMutableSet set], 0);
            if (username)
                return username;
        }
    }
    return nil;
}

static id MGDirectAudioCandidateObject(UIView *view) {
    NSArray<NSString *> *selectors = @[ @"viewModel", @"messageViewModel", @"audioMessageViewModel", @"model", @"message", @"item" ];
    for (NSString *selector in selectors) {
        id value = MGDirectValueForSelectorNamed(view, selector);
        if (value)
            return value;
    }
    for (NSString *ivar in @[ @"_viewModel", @"_messageViewModel", @"_audioMessageViewModel", @"_model", @"_message", @"_item" ]) {
        id value = MGDirectIvarValue(view, ivar.UTF8String);
        if (value)
            return value;
    }
    return view;
}

MGAudioItem *MGDirectAudioItemForView(UIView *view, MGAudioSource source) {
    id object = MGDirectAudioCandidateObject(view);
    MGAudioItem *item = [MGAudioDownloadCoordinator audioItemFromMediaObject:object source:source];
    if (!item && view.superview) {
        item = [MGAudioDownloadCoordinator audioItemFromMediaObject:MGDirectAudioCandidateObject(view.superview) source:source];
    }
    if (!item)
        return nil;
    NSString *username = MGDirectAudioResolvedUsernameNearView(view, object);
    if (username.length > 0) {
        item.artist = username;
    } else if (!item.artist.length) {
        item.artist = @"direct";
    }
    return item;
}

void MGDirectPresentAudioActions(UIView *view, MGAudioSource source) {
    MGAudioItem *item = MGDirectAudioItemForView(view, source);
    if (!item) {
        MGNotify(kMGNotificationDownloadShare, MGL(@"GENERAL_AUDIO_PAGE_DOWNLOAD_COULD_NOT_FIND_AUDIO_URL_TEXT"), MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_REFRESH_THREAD_TRY_AGAIN_IF_URL_EXPIRED_TEXT"), @"error_filled", MGNotificationToneError);
        return;
    }

    MGGallerySaveMetadata *metadata = [[MGGallerySaveMetadata alloc] init];
    metadata.source = (int16_t)[item gallerySource];
    metadata.sourceUsername = item.artist.length > 0 ? item.artist : @"direct";
    metadata.sourceMediaPK = item.mediaIdentifier;
    metadata.sourceMediaURLString = item.sourceURLString ?: item.url.absoluteString;

    UIViewController *presenter = [MGUtils viewControllerForAncestralView:view] ?: topMostController();
    [MGIGAlertPresenter presentActionSheetFromViewController:presenter
                                                        title:MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE")
                                                      message:nil
                                                      actions:@[
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_FILES")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionSaveToFiles item:item presenter:presenter sourceView:view metadata:metadata notificationIdentifier:kMGNotificationDownloadAudio];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SHARE_AUDIO")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndShare item:item presenter:presenter sourceView:view metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioShare];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_SAVE_AUDIO_GALLERY")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionConvertAndSaveToGallery item:item presenter:presenter sourceView:view metadata:metadata notificationIdentifier:kMGNotificationDownloadAudioGallery];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_PLAY_AUDIO")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionPlay item:item presenter:presenter sourceView:view metadata:metadata notificationIdentifier:kMGNotificationPlayAudio];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_COPY_AUDIO_DOWNLOAD_URL")
                                                                                      style:MGIGAlertActionStyleDefault
                                                                                    handler:^{
                                                                                        [MGAudioDownloadCoordinator performAction:MGAudioActionCopyURL item:item presenter:presenter sourceView:view metadata:metadata notificationIdentifier:kMGNotificationCopyAudioURL];
                                                                                    }],
                                                          [MGIGAlertAction actionWithTitle:MGL(@"ALERT_ACTION_CANCEL")
                                                                                      style:MGIGAlertActionStyleCancel
                                                                                    handler:nil]
                                                      ]];
}
