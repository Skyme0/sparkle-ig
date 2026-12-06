#import "MGStrings.h"
#import "MGActionButtonConfiguration.h"
#import "../../Settings/MGPreferences.h"
#import "../../Utils.h"
#import "MGActionDescriptor.h"

static NSArray<NSString *> *MGFilteredActionArray(NSArray *values, NSArray<NSString *> *supported) {
    NSMutableOrderedSet<NSString *> *filtered = [NSMutableOrderedSet orderedSet];
    for (id value in values) {
        if ([value isKindOfClass:[NSString class]] && [supported containsObject:value]) {
            [filtered addObject:value];
        }
    }
    return filtered.array;
}

static NSArray<NSString *> *MGFilteredUniqueActionArray(NSArray *values, NSArray<NSString *> *supported) {
    return MGFilteredActionArray(values, supported);
}

static NSString *MGDefaultSectionTitleKey(NSString *identifier) {
    return @{
        @"more" : @"MESSAGES_DELETED_MESSAGES_MORE_TEXT",
        @"audio" : @"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE",
        @"zoom" : @"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_ZOOM_TEXT",
        @"copy" : @"FEED_COMMENT_ACTIONS_COPY_TEXT",
        @"download" : @"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT",
        @"bulk" : @"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_BULK_TEXT",
    }[identifier];
}

// Before i18n, and during its first implementation, default section titles
// were persisted as display text. Recognize a default in any shipped language
// and resolve it again for the active language. Anything else is a real user
// override and must remain exactly as entered.
static void MGRelocalizePersistedDefaultSectionTitle(MGActionMenuSection *section) {
    NSString *key = MGDefaultSectionTitleKey(section.identifier);
    if (key.length == 0 || section.title.length == 0)
        return;
    for (NSString *language in [MGStrings supportedLanguages]) {
        if ([section.title isEqualToString:[MGStrings localized:key forLanguage:language]]) {
            section.title = MGL(key);
            return;
        }
    }
}

NSString *MGActionButtonTopicKeyForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
        return @"feed";
    case MGActionButtonSourceReels:
        return @"reels";
    case MGActionButtonSourceStories:
        return @"stories";
    case MGActionButtonSourceDirect:
        return @"msgs";
    case MGActionButtonSourceProfile:
        return @"profile";
    case MGActionButtonSourceInstants:
        return @"instants";
    }
}

NSString *MGActionButtonTopicTitleForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
        return MGL(@"FEED_TITLE");
    case MGActionButtonSourceReels:
        return MGL(@"REELS_TITLE");
    case MGActionButtonSourceStories:
        return MGL(@"STORIES_OTHER_STORIES_TITLE");
    case MGActionButtonSourceDirect:
        return MGL(@"MESSAGES_CONFIRMATION_MESSAGES_TITLE");
    case MGActionButtonSourceProfile:
        return MGL(@"PROFILE_TITLE");
    case MGActionButtonSourceInstants:
        return MGL(@"INSTANTS_CONFIRMATION_INSTANTS_TITLE");
    }
}

NSArray<NSString *> *MGActionButtonSupportedActionsForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceReels:
        return @[
            kMGActionDownloadLibrary,
            kMGActionDownloadShare,
            kMGActionCopyDownloadLink,
            kMGActionCopyMedia,
            kMGActionDownloadGallery,
            kMGActionTrimSave,
            kMGActionEditSave,
            kMGActionDownloadAudio,
            kMGActionDownloadAudioShare,
            kMGActionDownloadAudioGallery,
            kMGActionPlayAudio,
            kMGActionCopyAudioURL,
            kMGActionExpand,
            kMGActionViewThumbnail,
            kMGActionCopyCaption,
            kMGActionOpenTopicSettings,
            kMGActionRepost
        ];
    case MGActionButtonSourceStories:
        return @[
            kMGActionDownloadLibrary,
            kMGActionDownloadShare,
            kMGActionCopyDownloadLink,
            kMGActionCopyMedia,
            kMGActionDownloadGallery,
            kMGActionTrimSave,
            kMGActionEditSave,
            kMGActionDownloadAudio,
            kMGActionDownloadAudioShare,
            kMGActionDownloadAudioGallery,
            kMGActionPlayAudio,
            kMGActionCopyAudioURL,
            kMGActionExpand,
            kMGActionViewThumbnail,
            kMGActionCopyLink,
            kMGActionStoryMentionsSheet,
            kMGActionToggleStorySeenUserRule,
            kMGActionToggleStoryAutoSaveUserRule,
            kMGActionOpenTopicSettings
        ];
    case MGActionButtonSourceDirect:
        return @[
            kMGActionDownloadLibrary,
            kMGActionDownloadShare,
            kMGActionCopyDownloadLink,
            kMGActionCopyMedia,
            kMGActionDownloadGallery,
            kMGActionTrimSave,
            kMGActionEditSave,
            kMGActionDownloadAudio,
            kMGActionDownloadAudioShare,
            kMGActionDownloadAudioGallery,
            kMGActionPlayAudio,
            kMGActionCopyAudioURL,
            kMGActionExpand,
            kMGActionViewThumbnail,
            kMGActionDeletedMessagesLog,
            kMGActionToggleDirectAutoSaveThreadRule,
            kMGActionOpenTopicSettings
        ];
    case MGActionButtonSourceInstants:
        return @[
            kMGActionDownloadLibrary,
            kMGActionDownloadShare,
            kMGActionCopyDownloadLink,
            kMGActionCopyMedia,
            kMGActionDownloadGallery,
            kMGActionTrimSave,
            kMGActionEditSave,
            kMGActionExpand,
            kMGActionViewThumbnail,
            kMGActionToggleInstantsAutoSaveUserRule,
            kMGActionToggleInstantsManualSeenUserRule,
            kMGActionOpenTopicSettings
        ];
    case MGActionButtonSourceProfile:
        return @[
            kMGActionDownloadLibrary,
            kMGActionDownloadShare,
            kMGActionCopyDownloadLink,
            kMGActionCopyMedia,
            kMGActionDownloadGallery,
            kMGActionEditSave,
            kMGActionExpand,
            kMGActionProfileCopyInfo,
            kMGActionToggleProfileStorySeenUserRule,
            kMGActionToggleProfileMessagesSeenUserRule,
            kMGActionOpenTopicSettings
        ];
    }
}

NSArray<NSString *> *MGActionButtonBulkDownloadSupportedActionsForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceReels:
    case MGActionButtonSourceStories:
    case MGActionButtonSourceInstants:
    case MGActionButtonSourceDirect:
        return @[
            kMGActionDownloadAllLibrary,
            kMGActionDownloadAllShare,
            kMGActionDownloadAllGallery
        ];
    case MGActionButtonSourceProfile:
        return @[];
    }
}

NSArray<NSString *> *MGActionButtonBulkCopySupportedActionsForSource(MGActionButtonSource source) {
    switch (source) {
    case MGActionButtonSourceFeed:
    case MGActionButtonSourceReels:
    case MGActionButtonSourceStories:
    case MGActionButtonSourceInstants:
    case MGActionButtonSourceDirect:
        return @[
            kMGActionDownloadAllClipboard,
            kMGActionDownloadAllLinks
        ];
    case MGActionButtonSourceProfile:
        return @[];
    }
}

// Maps a single-item action identifier to its bulk "all" counterpart, or nil
// when the action has no bulk equivalent.
static NSString *MGBulkAllIdentifierForBaseAction(NSString *identifier) {
    if ([identifier isEqualToString:kMGActionDownloadLibrary])
        return kMGActionDownloadAllLibrary;
    if ([identifier isEqualToString:kMGActionDownloadShare])
        return kMGActionDownloadAllShare;
    if ([identifier isEqualToString:kMGActionDownloadGallery])
        return kMGActionDownloadAllGallery;
    if ([identifier isEqualToString:kMGActionCopyMedia])
        return kMGActionDownloadAllClipboard;
    if ([identifier isEqualToString:kMGActionCopyDownloadLink])
        return kMGActionDownloadAllLinks;
    return nil;
}

// Bulk destinations are derived from the user's single-item action config:
// every enabled single-item download/copy action contributes its bulk-all
// counterpart, in the same order. This keeps the "Bulk" menu in lockstep with
// the rest of the action button (no separate bulk store / editor).
static NSArray<NSString *> *MGDerivedBulkActionsForSource(MGActionButtonSource source, NSArray<NSString *> *supportedBulk) {
    if (supportedBulk.count == 0)
        return @[];
    MGActionButtonConfiguration *configuration =
        [MGActionButtonConfiguration configurationForSource:source
                                                  topicTitle:MGActionButtonTopicTitleForSource(source)
                                            supportedActions:MGActionButtonSupportedActionsForSource(source)
                                             defaultSections:MGActionButtonDefaultSectionsForSource(source)];
    NSMutableOrderedSet<NSString *> *result = [NSMutableOrderedSet orderedSet];
    for (MGActionMenuSection *section in [configuration visibleSections]) {
        for (NSString *identifier in section.actions) {
            NSString *bulk = MGBulkAllIdentifierForBaseAction(identifier);
            if (bulk && [supportedBulk containsObject:bulk]) {
                [result addObject:bulk];
            }
        }
    }
    return result.array;
}

NSArray<NSString *> *MGActionButtonConfiguredBulkDownloadActionsForSource(MGActionButtonSource source) {
    return MGDerivedBulkActionsForSource(source, MGActionButtonBulkDownloadSupportedActionsForSource(source));
}

NSArray<NSString *> *MGActionButtonConfiguredBulkCopyActionsForSource(MGActionButtonSource source) {
    return MGDerivedBulkActionsForSource(source, MGActionButtonBulkCopySupportedActionsForSource(source));
}

NSArray<MGActionMenuSection *> *MGActionButtonDefaultSectionsForSource(MGActionButtonSource source) {
    NSMutableArray<MGActionMenuSection *> *sections = [NSMutableArray array];
    NSArray<NSString *> *downloadActions = @[
        kMGActionDownloadLibrary,
        kMGActionDownloadShare,
        kMGActionDownloadGallery,
        kMGActionEditSave,
        kMGActionTrimSave
    ];
    NSArray<NSString *> *audioActions = (source == MGActionButtonSourceFeed ||
                                         source == MGActionButtonSourceReels ||
                                         source == MGActionButtonSourceStories ||
                                         source == MGActionButtonSourceDirect)
                                            ? @[
                                                  kMGActionDownloadAudio,
                                                  kMGActionDownloadAudioShare,
                                                  kMGActionDownloadAudioGallery,
                                                  kMGActionPlayAudio,
                                                  kMGActionCopyAudioURL
                                              ]
                                            : @[];
    // Zoom: expand + view thumbnail (profile has no thumbnail).
    NSArray<NSString *> *zoomActions = (source == MGActionButtonSourceProfile)
                                           ? @[ kMGActionExpand ]
                                           : @[ kMGActionExpand, kMGActionViewThumbnail ];
    NSArray<NSString *> *copyActions = (source == MGActionButtonSourceProfile)
                                           ? @[ kMGActionCopyDownloadLink, kMGActionCopyMedia, kMGActionProfileCopyInfo ]
                                           : ((source == MGActionButtonSourceFeed || source == MGActionButtonSourceReels)
                                                  ? @[ kMGActionCopyDownloadLink, kMGActionCopyMedia, kMGActionCopyCaption ]
                                                  : ((source == MGActionButtonSourceStories)
                                                         ? @[ kMGActionCopyLink, kMGActionCopyDownloadLink, kMGActionCopyMedia ]
                                                         : @[ kMGActionCopyDownloadLink, kMGActionCopyMedia ]));
    NSArray<NSString *> *moreActions;
    if (source == MGActionButtonSourceFeed || source == MGActionButtonSourceReels) {
        moreActions = @[ kMGActionRepost, kMGActionOpenTopicSettings ];
    } else if (source == MGActionButtonSourceStories) {
        moreActions = @[ kMGActionStoryMentionsSheet, kMGActionToggleStorySeenUserRule, kMGActionToggleStoryAutoSaveUserRule, kMGActionOpenTopicSettings ];
    } else if (source == MGActionButtonSourceDirect) {
        moreActions = @[ kMGActionDeletedMessagesLog, kMGActionToggleDirectAutoSaveThreadRule, kMGActionOpenTopicSettings ];
    } else if (source == MGActionButtonSourceProfile) {
        moreActions = @[ kMGActionToggleProfileStorySeenUserRule, kMGActionToggleProfileMessagesSeenUserRule, kMGActionOpenTopicSettings ];
    } else if (source == MGActionButtonSourceInstants) {
        moreActions = @[ kMGActionToggleInstantsAutoSaveUserRule, kMGActionToggleInstantsManualSeenUserRule, kMGActionOpenTopicSettings ];
    } else {
        moreActions = @[ kMGActionOpenTopicSettings ];
    }

    if (moreActions.count > 0) {
        [sections addObject:[MGActionMenuSection sectionWithIdentifier:@"more"
                                                                  title:MGL(@"MESSAGES_DELETED_MESSAGES_MORE_TEXT")
                                                               iconName:@"more"
                                                            collapsible:YES
                                                                actions:moreActions]];
    }
    if (audioActions.count > 0) {
        [sections addObject:[MGActionMenuSection sectionWithIdentifier:@"audio"
                                                                  title:MGL(@"MESSAGES_DIRECT_MESSAGE_MENU_AUDIO_TITLE")
                                                               iconName:@"audio_upload"
                                                            collapsible:YES
                                                                actions:audioActions]];
    }
    if (zoomActions.count > 0) {
        [sections addObject:[MGActionMenuSection sectionWithIdentifier:@"zoom"
                                                                  title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_ZOOM_TEXT")
                                                               iconName:@"zoom"
                                                            collapsible:YES
                                                                actions:zoomActions]];
    }
    [sections addObject:[MGActionMenuSection sectionWithIdentifier:@"copy"
                                                              title:MGL(@"FEED_COMMENT_ACTIONS_COPY_TEXT")
                                                           iconName:@"copy"
                                                        collapsible:YES
                                                            actions:copyActions]];
    [sections addObject:[MGActionMenuSection sectionWithIdentifier:@"download"
                                                              title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_DOWNLOAD_TEXT")
                                                           iconName:@"download"
                                                        collapsible:YES
                                                            actions:downloadActions]];
    return sections;
}

@implementation MGActionButtonConfiguration

+ (instancetype)configurationForSource:(MGActionButtonSource)source
                            topicTitle:(NSString *)topicTitle
                      supportedActions:(NSArray<NSString *> *)supportedActions
                       defaultSections:(NSArray<MGActionMenuSection *> *)defaultSections {
    MGActionButtonConfiguration *configuration = [[self alloc] init];
    configuration.source = source;
    configuration.topicTitle = topicTitle.length > 0 ? topicTitle : MGActionButtonTopicTitleForSource(source);
    configuration.supportedActions = supportedActions.count > 0 ? supportedActions : MGActionButtonSupportedActionsForSource(source);
    configuration.sections = [NSMutableArray array];
    configuration.disabledActions = [NSMutableArray array];
    configuration.unassignedActions = [NSMutableArray array];

    id storedValue = MGPreferenceObjectForKey([configuration configDefaultsKey]);
    NSDictionary *stored = [storedValue isKindOfClass:[NSDictionary class]] ? storedValue : nil;
    if ([stored isKindOfClass:[NSDictionary class]]) {
        NSArray *storedSections = [stored[@"sections"] isKindOfClass:[NSArray class]] ? stored[@"sections"] : @[];
        for (NSDictionary *dictionary in storedSections) {
            MGActionMenuSection *section = [MGActionMenuSection sectionFromDictionary:dictionary];
            if (section) {
                MGRelocalizePersistedDefaultSectionTitle(section);
                [configuration.sections addObject:section];
            }
        }
        [configuration.disabledActions addObjectsFromArray:MGFilteredActionArray(stored[@"disabled_actions"], configuration.supportedActions)];
        [configuration.unassignedActions addObjectsFromArray:MGFilteredActionArray(stored[@"unassigned_actions"], configuration.supportedActions)];
    }

    if (configuration.sections.count == 0) {
        for (MGActionMenuSection *section in (defaultSections.count > 0 ? defaultSections : MGActionButtonDefaultSectionsForSource(source))) {
            [configuration.sections addObject:[section copy]];
        }
    }

    // Ensure a reorderable "Bulk" section exists on sources that support bulk
    // downloads. Its contents are derived from the single-item actions, so it has
    // no stored actions of its own; users reorder/rename it like any section.
    // Injected here (not only in the defaults) so existing persisted configs pick
    // it up too. Profile has no bulk support, so it is skipped there.
    if (MGActionButtonBulkDownloadSupportedActionsForSource(source).count > 0 ||
        MGActionButtonBulkCopySupportedActionsForSource(source).count > 0) {
        BOOL hasBulkSection = NO;
        for (MGActionMenuSection *section in configuration.sections) {
            if ([section.identifier isEqualToString:@"bulk"]) {
                hasBulkSection = YES;
                break;
            }
        }
        if (!hasBulkSection) {
            MGActionMenuSection *bulkSection = [MGActionMenuSection sectionWithIdentifier:@"bulk"
                                                                                      title:MGL(@"ACTION_BUTTON_ACTION_BUTTON_CONFIGURATION_BULK_TEXT")
                                                                                   iconName:@"carousel"
                                                                                collapsible:YES
                                                                                    actions:@[]];
            // Appended last so the Bulk section is the bottom-most when available.
            [configuration.sections addObject:bulkSection];
        }
    }

    // Adopt the Instants auto-save toggle into configs saved before it existed.
    // Without this, `normalize` files any newly supported action under "unassigned",
    // so an existing user would never see the action unless they went looking for it
    // in the action editor -- and the whole point of the action is discoverability.
    // Only configs that have never mentioned it are touched: once the editor saves,
    // a deliberate unassign or disable is recorded and respected from then on.
    if (stored && source == MGActionButtonSourceInstants) {
        [configuration adoptAction:kMGActionToggleInstantsAutoSaveUserRule intoSectionWithIdentifier:@"more"];
        [configuration adoptAction:kMGActionToggleInstantsManualSeenUserRule intoSectionWithIdentifier:@"more"];
    }

    // Same for the story Copy Link action, which arrived after story configs could be saved.
    if (stored && source == MGActionButtonSourceStories) {
        [configuration adoptAction:kMGActionCopyLink intoSectionWithIdentifier:@"copy"];
    }

    [configuration normalize];
    return configuration;
}

- (void)adoptAction:(NSString *)identifier intoSectionWithIdentifier:(NSString *)sectionIdentifier {
    if (![self.supportedActions containsObject:identifier])
        return;
    if ([self.disabledActions containsObject:identifier] || [self.unassignedActions containsObject:identifier])
        return;
    for (MGActionMenuSection *section in self.sections) {
        if ([section.actions containsObject:identifier])
            return;
    }

    MGActionMenuSection *target = [self sectionWithIdentifier:sectionIdentifier];
    if (!target)
        return; // the user removed the section; leave the action unassigned
    target.actions = [target.actions arrayByAddingObject:identifier];
}

- (NSString *)configDefaultsKey {
    return MGPrefActionButtonConfigKey(MGActionButtonTopicKeyForSource(self.source));
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableArray *sectionDictionaries = [NSMutableArray array];
    for (MGActionMenuSection *section in self.sections) {
        [sectionDictionaries addObject:[section dictionaryRepresentation]];
    }
    return @{
        @"sections" : sectionDictionaries,
        @"disabled_actions" : [self.disabledActions copy] ?: @[],
        @"unassigned_actions" : [self.unassignedActions copy] ?: @[]
    };
}

- (void)save {
    [self normalize];
    MGPreferenceSetObject([self dictionaryRepresentation], [self configDefaultsKey]);
    [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
}

- (NSArray<NSString *> *)assignedActions {
    NSMutableOrderedSet<NSString *> *assigned = [NSMutableOrderedSet orderedSet];
    for (MGActionMenuSection *section in self.sections) {
        for (NSString *identifier in section.actions) {
            if ([self.supportedActions containsObject:identifier]) {
                [assigned addObject:identifier];
            }
        }
    }
    return assigned.array;
}

- (void)normalize {
    NSArray<NSString *> *supported = self.supportedActions ?: @[];
    NSMutableOrderedSet<NSString *> *seen = [NSMutableOrderedSet orderedSet];
    NSMutableArray<MGActionMenuSection *> *normalizedSections = [NSMutableArray array];

    for (MGActionMenuSection *section in self.sections ?: @[]) {
        if (![section isKindOfClass:[MGActionMenuSection class]])
            continue;
        if (section.identifier.length == 0)
            section.identifier = NSUUID.UUID.UUIDString;
        if (section.title.length == 0)
            section.title = MGL(@"SETTINGS_ACTION_SECTION_EDIT_SECTION_TEXT");
        if (section.iconName.length == 0)
            section.iconName = @"more";

        NSArray<NSString *> *filteredActions = MGFilteredActionArray(section.actions, supported);
        NSMutableArray<NSString *> *uniqueActions = [NSMutableArray array];
        for (NSString *identifier in filteredActions) {
            if ([seen containsObject:identifier])
                continue;
            [seen addObject:identifier];
            [uniqueActions addObject:identifier];
        }
        section.actions = uniqueActions;
        [normalizedSections addObject:section];
    }

    self.sections = normalizedSections;
    self.disabledActions = [MGFilteredActionArray(self.disabledActions, supported) mutableCopy];

    NSMutableOrderedSet<NSString *> *unassigned = [NSMutableOrderedSet orderedSetWithArray:MGFilteredActionArray(self.unassignedActions, supported)];
    for (NSString *identifier in supported) {
        if (![seen containsObject:identifier]) {
            [unassigned addObject:identifier];
        }
    }
    self.unassignedActions = unassigned.array.mutableCopy;
}

- (nullable MGActionMenuSection *)sectionWithIdentifier:(NSString *)identifier {
    for (MGActionMenuSection *section in self.sections) {
        if ([section.identifier isEqualToString:identifier])
            return section;
    }
    return nil;
}

- (NSArray<MGActionMenuSection *> *)visibleSections {
    NSMutableArray<MGActionMenuSection *> *visible = [NSMutableArray array];
    for (MGActionMenuSection *section in self.sections) {
        NSMutableArray<NSString *> *actions = [NSMutableArray array];
        for (NSString *identifier in section.actions) {
            if (![self.disabledActions containsObject:identifier] && ![self.unassignedActions containsObject:identifier]) {
                [actions addObject:identifier];
            }
        }
        if (actions.count == 0)
            continue;
        [visible addObject:[MGActionMenuSection sectionWithIdentifier:section.identifier
                                                                 title:section.title
                                                              iconName:section.iconName
                                                           collapsible:section.collapsible
                                                               actions:actions]];
    }
    return visible;
}

- (nullable NSString *)sectionIdentifierForAction:(NSString *)identifier {
    for (MGActionMenuSection *section in self.sections) {
        if ([section.actions containsObject:identifier]) {
            return section.identifier;
        }
    }
    return nil;
}

- (void)setAction:(NSString *)identifier assignedToSectionIdentifier:(NSString *)sectionIdentifier {
    if (![self.supportedActions containsObject:identifier])
        return;

    for (MGActionMenuSection *section in self.sections) {
        [section.actions removeObject:identifier];
    }
    [self.unassignedActions removeObject:identifier];

    if (sectionIdentifier.length > 0) {
        MGActionMenuSection *section = [self sectionWithIdentifier:sectionIdentifier];
        if (section && ![section.actions containsObject:identifier]) {
            [section.actions addObject:identifier];
        }
    } else {
        if (![self.unassignedActions containsObject:identifier]) {
            [self.unassignedActions addObject:identifier];
        }
    }
    [self normalize];
}

- (void)moveSectionFromIndex:(NSInteger)sourceIndex toIndex:(NSInteger)destinationIndex {
    if (sourceIndex < 0 || destinationIndex < 0 || sourceIndex >= self.sections.count || destinationIndex >= self.sections.count)
        return;
    MGActionMenuSection *section = self.sections[sourceIndex];
    [self.sections removeObjectAtIndex:sourceIndex];
    [self.sections insertObject:section atIndex:destinationIndex];
}

- (void)moveActionInSectionIdentifier:(NSString *)sectionIdentifier fromIndex:(NSInteger)sourceIndex toIndex:(NSInteger)destinationIndex {
    MGActionMenuSection *section = [self sectionWithIdentifier:sectionIdentifier];
    if (!section)
        return;
    if (sourceIndex < 0 || destinationIndex < 0 || sourceIndex >= section.actions.count || destinationIndex >= section.actions.count)
        return;
    NSString *identifier = section.actions[sourceIndex];
    [section.actions removeObjectAtIndex:sourceIndex];
    [section.actions insertObject:identifier atIndex:destinationIndex];
}

@end

NSArray<NSString *> *MGProfileCopyInfoSupportedActions(void) {
    return @[
        kMGActionProfileCopyID,
        kMGActionProfileCopyUsername,
        kMGActionProfileCopyName,
        kMGActionProfileCopyBio,
        kMGActionProfileCopyLink
    ];
}

NSArray<NSString *> *MGProfileConfiguredCopyInfoActions(void) {
    NSArray<NSString *> *supported = MGProfileCopyInfoSupportedActions();
    id storedValue = MGPreferenceObjectForKey(@"profile_action_btn_copy_info_submenu_actions");
    NSArray *stored = [storedValue isKindOfClass:[NSArray class]] ? storedValue : nil;
    NSArray<NSString *> *filtered = MGFilteredUniqueActionArray(stored, supported);
    return filtered.count > 0 ? filtered : supported;
}

void MGProfileSetConfiguredCopyInfoActions(NSArray<NSString *> *actions) {
    MGPreferenceSetObject(MGFilteredUniqueActionArray(actions, MGProfileCopyInfoSupportedActions()),
                           @"profile_action_btn_copy_info_submenu_actions");
    [[NSNotificationCenter defaultCenter] postNotificationName:MGActionButtonConfigurationDidChangeNotification object:nil];
}
