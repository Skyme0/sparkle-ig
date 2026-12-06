#import "MGDirectInboxMenu.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../Utils.h"

@interface MGDirectInboxMenuEntry : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) NSInteger order;
@property (nonatomic, copy) MGDirectInboxMenuProvider provider;
@end

@implementation MGDirectInboxMenuEntry
@end

@interface MGDirectInboxMenuTransformerEntry : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) NSInteger order;
@property (nonatomic, copy) MGDirectInboxMenuTransformer transformer;
@end

@implementation MGDirectInboxMenuTransformerEntry
@end

static NSMutableArray<MGDirectInboxMenuEntry *> *MGDirectInboxMenuEntries;
static NSMutableArray<MGDirectInboxMenuTransformerEntry *> *MGDirectInboxMenuTransformerEntries;

// Two inbox view controllers implement this delegate callback and which one backs
// the inbox is decided server side, so both are hooked and each keeps its own
// original implementation.
static id (*MGDirectOrigInboxContextMenu)(id, SEL, id);
static id (*MGDirectOrigInboxSwiftContextMenu)(id, SEL, id);
static id (*MGDirectOrigInboxLegacyContextMenu)(id, SEL, id);

static id MGDirectInboxMenuKVCObject(id target, NSString *key) {
    if (!target || key.length == 0)
        return nil;
    @try {
        return [target valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

void MGDirectInboxMenuRegisterProvider(NSString *identifier, NSInteger order, MGDirectInboxMenuProvider provider) {
    if (identifier.length == 0 || !provider)
        return;
    if (!MGDirectInboxMenuEntries)
        MGDirectInboxMenuEntries = [NSMutableArray array];

    [MGDirectInboxMenuEntries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MGDirectInboxMenuEntry *entry, NSDictionary *bindings) {
                                    (void)bindings;
                                    return ![entry.identifier isEqualToString:identifier];
                                }]];

    MGDirectInboxMenuEntry *entry = [MGDirectInboxMenuEntry new];
    entry.identifier = identifier;
    entry.order = order;
    entry.provider = provider;
    [MGDirectInboxMenuEntries addObject:entry];
    [MGDirectInboxMenuEntries sortUsingComparator:^NSComparisonResult(MGDirectInboxMenuEntry *a, MGDirectInboxMenuEntry *b) {
        if (a.order == b.order)
            return [a.identifier compare:b.identifier];
        return a.order < b.order ? NSOrderedAscending : NSOrderedDescending;
    }];
}

void MGDirectInboxMenuRegisterTransformer(NSString *identifier, NSInteger order, MGDirectInboxMenuTransformer transformer) {
    if (identifier.length == 0 || !transformer)
        return;
    if (!MGDirectInboxMenuTransformerEntries)
        MGDirectInboxMenuTransformerEntries = [NSMutableArray array];

    [MGDirectInboxMenuTransformerEntries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MGDirectInboxMenuTransformerEntry *entry, NSDictionary *bindings) {
                                               (void)bindings;
                                               return ![entry.identifier isEqualToString:identifier];
                                           }]];

    MGDirectInboxMenuTransformerEntry *entry = [MGDirectInboxMenuTransformerEntry new];
    entry.identifier = identifier;
    entry.order = order;
    entry.transformer = transformer;
    [MGDirectInboxMenuTransformerEntries addObject:entry];
    [MGDirectInboxMenuTransformerEntries sortUsingComparator:^NSComparisonResult(MGDirectInboxMenuTransformerEntry *a, MGDirectInboxMenuTransformerEntry *b) {
        if (a.order == b.order)
            return [a.identifier compare:b.identifier];
        return a.order < b.order ? NSOrderedAscending : NSOrderedDescending;
    }];
}

/// Walks from the tapped index path to the thread view model behind it. The Swift
/// view controller stores its adapter under an unprefixed ivar name, so all three
/// spellings are tried.
static id MGDirectInboxMenuViewModelForIndexPath(id controller, id indexPath) {
    id adapter = MGDirectInboxMenuKVCObject(controller, @"listAdapter");
    if (!adapter)
        adapter = [MGUtils getIvarForObj:controller name:"_listAdapter"];
    if (!adapter)
        adapter = [MGUtils getIvarForObj:controller name:"listAdapter"];
    if (!adapter || ![indexPath respondsToSelector:@selector(section)]) {
        MGLog(@"Messages", @"[MartyGram InboxMenu] Skipped: missing adapter/indexPath controller=%@<%p>",
               NSStringFromClass([controller class]),
               controller);
        return nil;
    }

    SEL sectionControllerSelector = NSSelectorFromString(@"sectionControllerForSection:");
    if (![adapter respondsToSelector:sectionControllerSelector]) {
        MGLog(@"Messages", @"[MartyGram InboxMenu] Skipped: adapter lacks sectionControllerForSection adapter=%@<%p>",
               NSStringFromClass([adapter class]),
               adapter);
        return nil;
    }

    NSInteger section = [(NSIndexPath *)indexPath section];
    id sectionController = ((id (*)(id, SEL, NSInteger))objc_msgSend)(adapter, sectionControllerSelector, section);
    id viewModel = MGDirectInboxMenuKVCObject(sectionController, @"viewModel");
    if (!viewModel)
        viewModel = [MGUtils getIvarForObj:sectionController name:"_viewModel"];
    if (!viewModel)
        viewModel = MGDirectInboxMenuKVCObject(sectionController, @"item");
    if (!viewModel)
        viewModel = [MGUtils getIvarForObj:sectionController name:"_item"];

    if (!viewModel) {
        MGLog(@"Messages", @"[MartyGram InboxMenu] Skipped: missing viewModel section=%ld sectionController=%@<%p>",
               (long)section,
               NSStringFromClass([sectionController class]),
               sectionController);
    }
    return viewModel;
}

static id MGDirectInboxMenuWrapConfigurationForViewModel(id viewModel, id configuration) {
    if (MGDirectInboxMenuEntries.count == 0 && MGDirectInboxMenuTransformerEntries.count == 0)
        return configuration;
    if (![configuration isKindOfClass:[UIContextMenuConfiguration class]])
        return configuration;
    if (!viewModel)
        return configuration;

    MGDirectThreadContext *context = MGDirectThreadContextFromInboxViewModel(viewModel);
    if (context.threadId.length == 0) {
        MGLog(@"Messages", @"[MartyGram InboxMenu] Skipped: no thread context viewModel=%@<%p>",
               NSStringFromClass([viewModel class]),
               viewModel);
        return configuration;
    }

    UIContextMenuConfiguration *original = (UIContextMenuConfiguration *)configuration;
    UIContextMenuActionProvider originalProvider = MGDirectInboxMenuKVCObject(original, @"actionProvider");
    UIContextMenuContentPreviewProvider originalPreview = MGDirectInboxMenuKVCObject(original, @"previewProvider");
    id<NSCopying> originalIdentifier = MGDirectInboxMenuKVCObject(original, @"identifier");
    NSArray<MGDirectInboxMenuEntry *> *entries = [MGDirectInboxMenuEntries copy];
    NSArray<MGDirectInboxMenuTransformerEntry *> *transformerEntries = [MGDirectInboxMenuTransformerEntries copy];

    UIContextMenuActionProvider wrappedProvider = ^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIMenu *baseMenu = nil;
        @try {
            baseMenu = originalProvider ? originalProvider(suggestedActions) : [UIMenu menuWithChildren:suggestedActions ?: @[]];
        } @catch (NSException *exception) {
            MGLog(@"Messages", @"[MartyGram InboxMenu] Original provider failed threadId=%@ exception=%@ reason=%@",
                   context.threadId ?: @"(unknown)",
                   exception.name,
                   exception.reason);
            return [UIMenu menuWithChildren:suggestedActions ?: @[]];
        }
        if (![baseMenu isKindOfClass:[UIMenu class]]) {
            MGLog(@"Messages", @"[MartyGram InboxMenu] Original provider returned invalid menu threadId=%@ menu=%@",
                   context.threadId ?: @"(unknown)",
                   baseMenu);
            return [UIMenu menuWithChildren:suggestedActions ?: @[]];
        }

        for (MGDirectInboxMenuTransformerEntry *entry in transformerEntries) {
            UIMenu *transformedMenu = nil;
            @try {
                transformedMenu = entry.transformer(context, viewModel, baseMenu);
            } @catch (NSException *exception) {
                MGLog(@"Messages", @"[MartyGram InboxMenu] Transformer %@ threw exception=%@ reason=%@",
                       entry.identifier,
                       exception.name,
                       exception.reason);
                continue;
            }
            if ([transformedMenu isKindOfClass:[UIMenu class]])
                baseMenu = transformedMenu;
        }

        NSMutableArray<UIMenuElement *> *martygramElements = [NSMutableArray array];
        for (MGDirectInboxMenuEntry *entry in entries) {
            NSArray<UIMenuElement *> *elements = nil;
            @try {
                elements = entry.provider(context, viewModel);
            } @catch (NSException *exception) {
                MGLog(@"Messages", @"[MartyGram InboxMenu] Provider %@ threw exception=%@ reason=%@",
                       entry.identifier,
                       exception.name,
                       exception.reason);
                continue;
            }
            for (UIMenuElement *element in elements ?: @[]) {
                if ([element isKindOfClass:[UIMenuElement class]])
                    [martygramElements addObject:element];
            }
        }
        if (martygramElements.count == 0)
            return baseMenu;

        // An inline menu renders as its own divided section rather than a nested
        // row, and putting it first in `children` keeps MartyGram's rows above
        // Instagram's own actions.
        UIMenu *martygramSection = [UIMenu menuWithTitle:@""
                                                 image:nil
                                            identifier:nil
                                               options:UIMenuOptionsDisplayInline
                                              children:martygramElements];
        NSMutableArray<UIMenuElement *> *children = [NSMutableArray arrayWithObject:martygramSection];
        [children addObjectsFromArray:baseMenu.children ?: @[]];
        return [baseMenu menuByReplacingChildren:children];
    };

    return [UIContextMenuConfiguration configurationWithIdentifier:originalIdentifier
                                                  previewProvider:originalPreview
                                                   actionProvider:wrappedProvider];
}

// Newer builds hand the delegate an index path and expect the callee to find the
// thread behind it; older ones pass the view model straight in. Both funnel into the
// same wrap, so a feature's rows never depend on which callback is live.
static id MGDirectInboxMenuWrapConfiguration(id controller, id indexPath, id configuration) {
    if (![configuration isKindOfClass:[UIContextMenuConfiguration class]])
        return configuration;
    return MGDirectInboxMenuWrapConfigurationForViewModel(MGDirectInboxMenuViewModelForIndexPath(controller, indexPath),
                                                           configuration);
}

static id MGDirectInboxContextMenu(id self, SEL _cmd, id indexPath) {
    return MGDirectInboxMenuWrapConfiguration(self, indexPath, MGDirectOrigInboxContextMenu(self, _cmd, indexPath));
}

static id MGDirectInboxSwiftContextMenu(id self, SEL _cmd, id indexPath) {
    return MGDirectInboxMenuWrapConfiguration(self, indexPath, MGDirectOrigInboxSwiftContextMenu(self, _cmd, indexPath));
}

static id MGDirectInboxLegacyContextMenu(id self, SEL _cmd, id viewModel) {
    return MGDirectInboxMenuWrapConfigurationForViewModel(viewModel, MGDirectOrigInboxLegacyContextMenu(self, _cmd, viewModel));
}

static BOOL MGDirectInboxMenuHookClass(Class inboxClass, SEL selector, IMP replacement, IMP *orig) {
    if (!inboxClass || !class_getInstanceMethod(inboxClass, selector))
        return NO;

    MSHookMessageEx(inboxClass, selector, replacement, orig);
    MGLog(@"Messages", @"[MartyGram InboxMenu] Installed inbox context menu hook class=%@", NSStringFromClass(inboxClass));
    return YES;
}

void MGDirectInboxMenuInstallHooksIfNeeded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL selector = NSSelectorFromString(@"networkingCoordinator_contextMenuConfigurationForThreadCellAtIndexPath:");
        BOOL installed = MGDirectInboxMenuHookClass(MGDirectObjCInboxClass(),
                                                     selector,
                                                     (IMP)MGDirectInboxContextMenu,
                                                     (IMP *)&MGDirectOrigInboxContextMenu);
        installed |= MGDirectInboxMenuHookClass(MGDirectSwiftInboxClass(),
                                                 selector,
                                                 (IMP)MGDirectInboxSwiftContextMenu,
                                                 (IMP *)&MGDirectOrigInboxSwiftContextMenu);
        if (!installed) {
            // Builds before the networking-coordinator callback existed build the
            // configuration from the view model itself.
            installed = MGDirectInboxMenuHookClass(MGDirectObjCInboxClass(),
                                                    NSSelectorFromString(@"_contextMenuConfigurationForThreadCellWithViewModel:"),
                                                    (IMP)MGDirectInboxLegacyContextMenu,
                                                    (IMP *)&MGDirectOrigInboxLegacyContextMenu);
        }
        if (!installed)
            MGLog(@"Messages", @"[MartyGram InboxMenu] No inbox context menu hook installed: no inbox class implements a known menu callback");
    });
}
