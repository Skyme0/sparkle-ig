#pragma once

#import "ActionButtonCore.h"
#import "MGActionMenuSection.h"
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface MGActionButtonConfiguration : NSObject

@property (nonatomic) MGActionButtonSource source;
@property (nonatomic, copy) NSString *topicTitle;
@property (nonatomic, copy) NSArray<NSString *> *supportedActions;
@property (nonatomic, strong) NSMutableArray<MGActionMenuSection *> *sections;
@property (nonatomic, strong) NSMutableArray<NSString *> *disabledActions;
@property (nonatomic, strong) NSMutableArray<NSString *> *unassignedActions;

+ (instancetype)configurationForSource:(MGActionButtonSource)source
                            topicTitle:(NSString *)topicTitle
                      supportedActions:(NSArray<NSString *> *)supportedActions
                       defaultSections:(NSArray<MGActionMenuSection *> *)defaultSections;

- (NSString *)configDefaultsKey;
- (NSDictionary *)dictionaryRepresentation;
- (void)save;
- (void)normalize;
- (nullable MGActionMenuSection *)sectionWithIdentifier:(NSString *)identifier;
- (NSArray<MGActionMenuSection *> *)visibleSections;
- (NSArray<NSString *> *)assignedActions;
- (nullable NSString *)sectionIdentifierForAction:(NSString *)identifier;
- (void)setAction:(NSString *)identifier assignedToSectionIdentifier:(nullable NSString *)sectionIdentifier;
- (void)moveSectionFromIndex:(NSInteger)sourceIndex toIndex:(NSInteger)destinationIndex;
- (void)moveActionInSectionIdentifier:(NSString *)sectionIdentifier fromIndex:(NSInteger)sourceIndex toIndex:(NSInteger)destinationIndex;

@end

FOUNDATION_EXPORT NSString *MGActionButtonTopicKeyForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSString *MGActionButtonTopicTitleForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSArray<NSString *> *MGActionButtonSupportedActionsForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSArray<MGActionMenuSection *> *MGActionButtonDefaultSectionsForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSArray<NSString *> *MGActionButtonBulkDownloadSupportedActionsForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSArray<NSString *> *MGActionButtonBulkCopySupportedActionsForSource(MGActionButtonSource source);
// Bulk destinations are derived from the configured single-item actions (see
// implementation); there is no separate bulk store to set.
FOUNDATION_EXPORT NSArray<NSString *> *MGActionButtonConfiguredBulkDownloadActionsForSource(MGActionButtonSource source);
FOUNDATION_EXPORT NSArray<NSString *> *MGActionButtonConfiguredBulkCopyActionsForSource(MGActionButtonSource source);

FOUNDATION_EXPORT NSArray<NSString *> *MGProfileCopyInfoSupportedActions(void);
FOUNDATION_EXPORT NSArray<NSString *> *MGProfileConfiguredCopyInfoActions(void);
FOUNDATION_EXPORT void MGProfileSetConfiguredCopyInfoActions(NSArray<NSString *> *actions);

NS_ASSUME_NONNULL_END
