#import "MGDiagnostics.h"

#import "../../App/MGFlexLoader.h"
#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../i18n/MGStrings.h"
#import "../UI/MGChipGlass.h"
#import "../UI/MGFont.h"
#import "../../Features/Tools/MGNetworkInterceptor.h"
#import "../../Features/Tools/MGNetworkInterceptorViewController.h"
#if MG_DEV
#import "../../Features/Interface/MGLiquidGlassBisect.h"
#import "../../Features/Interface/MGLiquidGlassGatesViewController.h"
#endif

// Floating debug button, shown from Tools > Diagnostics. It lives in its own
// window so it stays above stories, sheets and full-screen viewers without
// touching Instagram's view tree, and every report leaves its windows out.

static NSString *const kMGDebugButtonPositionKey = @"tools_debug_button_position";
static const CGFloat kMGDebugButtonSize = 48.0;
static const CGFloat kMGDebugButtonMargin = 10.0;

// Off at every launch: a report with on-screen text is an explicit choice.
static BOOL sMGDebugIncludeText = NO;

@interface MGDebugOverlayWindow : UIWindow
@end

@implementation MGDebugOverlayWindow
- (BOOL)canBecomeKeyWindow {
    return NO;
}

// Private UIWindow override: leaves the status bar style and visibility to
// Instagram's windows even though this one covers the screen.
- (BOOL)_canAffectStatusBarAppearance {
    return NO;
}
@end

// Set while the button's menu is on screen.
static BOOL sMGDebugMenuVisible = NO;

// Full screen so the button's menu has room to present: UIKit presents it in
// the button's own window, and a button-sized window clipped it to a blob.
// Touches that miss the button fall through to Instagram, except while the
// menu is open: the tap outside it that dismisses it must land here.
@interface MGDebugPassthroughWindow : MGDebugOverlayWindow
@end

@implementation MGDebugPassthroughWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (sMGDebugMenuVisible)
        return hit;
    return (hit == self || hit == self.rootViewController.view) ? nil : hit;
}
@end

@interface MGDebugMenuButton : UIButton
// Blur backing used where Liquid Glass is unavailable or off.
@property (nonatomic, strong, nullable) UIView *materialView;
@end

@implementation MGDebugMenuButton
// UIButton creates its image view lazily, after the backing was inserted, and
// can place it underneath; keep the backing at the bottom on every pass.
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.materialView)
        [self sendSubviewToBack:self.materialView];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
    willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration
                           animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    sMGDebugMenuVisible = YES;
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction
       willEndForConfiguration:(UIContextMenuConfiguration *)configuration
                      animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    sMGDebugMenuVisible = NO;
}
@end

static MGDebugPassthroughWindow *sMGDebugButtonWindow;
static MGDebugOverlayWindow *sMGDebugInspectWindow;

BOOL MGDebugButtonOwnsWindow(UIWindow *window) {
    return window && (window == sMGDebugButtonWindow || window == sMGDebugInspectWindow);
}

// MARK: - Sharing

// Hands Copy the report text itself and every other activity a .txt file, so
// it can be pasted into a chat as well as saved or attached.
@interface MGDebugReportItem : NSObject <UIActivityItemSource>
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSURL *fileURL;
@end

@implementation MGDebugReportItem
- (id)activityViewControllerPlaceholderItem:(UIActivityViewController *)controller {
    return self.fileURL;
}

- (id)activityViewController:(UIActivityViewController *)controller itemForActivityType:(UIActivityType)activityType {
    if ([activityType isEqualToString:UIActivityTypeCopyToPasteboard] || [activityType isEqualToString:UIActivityTypeMessage])
        return self.text;
    return self.fileURL;
}

- (NSString *)activityViewController:(UIActivityViewController *)controller subjectForActivityType:(UIActivityType)activityType {
    return self.fileURL.lastPathComponent;
}
@end

static void MGDebugShareReport(NSString *name, NSString *report) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *fileName = [NSString stringWithFormat:@"MartyGram-%@-%@.txt", name, [formatter stringFromDate:NSDate.date]];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:fileName]];
    NSError *error = nil;
    if (![report writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error])
        MGLog(@"Diagnostics", @"Could not write report %@: %@", fileName, error);

    MGDebugReportItem *item = [MGDebugReportItem new];
    item.text = report;
    item.fileURL = url;
    [MGUtils showShareVC:item];
}

// MARK: - Inspect mode

@interface MGDebugInspectController : UIViewController
@end

@implementation MGDebugInspectController {
    UIView *_highlight;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];

    UILabel *hint = [UILabel new];
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    hint.text = MGL(@"TOOLS_DEBUG_BUTTON_INSPECT_HINT");
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold] to:hint];
    hint.textColor = UIColor.labelColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;

    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.layer.cornerRadius = 20;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.clipsToBounds = YES;
    [pill.contentView addSubview:hint];
    [self.view addSubview:pill];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    cancel.translatesAutoresizingMaskIntoConstraints = NO;
    [cancel setTitle:MGL(@"ALERT_ACTION_CANCEL") forState:UIControlStateNormal];
    [MGFont apply:[MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightSemibold] to:cancel.titleLabel];
    cancel.tintColor = UIColor.labelColor;
    cancel.backgroundColor = UIColor.secondarySystemBackgroundColor;
    cancel.layer.cornerRadius = 22;
    cancel.layer.cornerCurve = kCACornerCurveContinuous;
    cancel.contentEdgeInsets = UIEdgeInsetsMake(0, 28, 0, 28);
    [cancel addTarget:self action:@selector(cancel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:cancel];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [pill.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [pill.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [pill.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [hint.topAnchor constraintEqualToAnchor:pill.contentView.topAnchor constant:10],
        [hint.bottomAnchor constraintEqualToAnchor:pill.contentView.bottomAnchor constant:-10],
        [hint.leadingAnchor constraintEqualToAnchor:pill.contentView.leadingAnchor constant:18],
        [hint.trailingAnchor constraintEqualToAnchor:pill.contentView.trailingAnchor constant:-18],
        [cancel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16],
        [cancel.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [cancel.heightAnchor constraintEqualToConstant:44],
    ]];

    [self.view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pick:)]];
}

- (void)cancel {
    sMGDebugInspectWindow.hidden = YES;
    sMGDebugInspectWindow = nil;
}

- (void)pick:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateRecognized || _highlight)
        return;
    UIWindow *window = self.view.window;
    CGPoint point = [window convertPoint:[recognizer locationInView:window] toCoordinateSpace:window.windowScene.coordinateSpace];
    UIView *selected = nil;
    NSString *report = MGDiagnosticsInspectReport(point, sMGDebugIncludeText, &selected);
    [[UIImpactFeedbackGenerator new] impactOccurred];

    // Outline the picked view briefly so it is clear what the report is about.
    self.view.backgroundColor = UIColor.clearColor;
    for (UIView *subview in self.view.subviews)
        subview.hidden = YES;
    if (selected) {
        CGRect frame = [selected convertRect:selected.bounds toCoordinateSpace:window.windowScene.coordinateSpace];
        _highlight = [[UIView alloc] initWithFrame:[window convertRect:frame fromCoordinateSpace:window.windowScene.coordinateSpace]];
        _highlight.layer.borderColor = UIColor.systemPinkColor.CGColor;
        _highlight.layer.borderWidth = 2;
        _highlight.backgroundColor = [UIColor.systemPinkColor colorWithAlphaComponent:0.15];
        [self.view addSubview:_highlight];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self cancel];
        MGDebugShareReport(@"Inspect", report);
    });
}
@end

static void MGDebugBeginInspect(void) {
    UIWindowScene *scene = sMGDebugButtonWindow.windowScene;
    if (!scene || sMGDebugInspectWindow)
        return;
    MGDebugOverlayWindow *window = [[MGDebugOverlayWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    window.windowLevel = sMGDebugButtonWindow.windowLevel - 1;
    window.backgroundColor = UIColor.clearColor;
    window.rootViewController = [MGDebugInspectController new];
    window.hidden = NO;
    sMGDebugInspectWindow = window;
}

// MARK: - Menu

static UIAction *MGDebugReportAction(NSString *title, NSString *icon, NSString *name, NSString * (^build)(BOOL includeText)) {
    return [UIAction actionWithTitle:title
                               image:[MGAssetUtils menuIconNamed:icon]
                          identifier:nil
                             handler:^(__unused UIAction *action) {
                                 MGDebugShareReport(name, build(sMGDebugIncludeText));
                             }];
}

// Record only the moment being investigated: start fresh, reproduce, stop and
// look, instead of digging through everything since launch.
static UIMenu *MGDebugNetworkMenu(void) {
    BOOL recording = MGNetworkInterceptorIsRecording();
    BOOL hasEntries = MGNetworkInterceptorEntries().count > 0;
    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    if (recording) {
        [children addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_NETWORK_STOP_AND_SHOW")
                                                image:[MGAssetUtils menuIconNamed:@"stop_filled"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  [MGNetworkInterceptorViewController setRecording:NO clearFirst:NO];
                                                  [MGNetworkInterceptorViewController present];
                                              }]];
        [children addObject:[UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_STOP_RECORDING")
                                                image:[MGAssetUtils menuIconNamed:@"pause"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  [MGNetworkInterceptorViewController setRecording:NO clearFirst:NO];
                                              }]];
    } else {
        [children addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_NETWORK_CLEAR_AND_RECORD")
                                                image:[MGAssetUtils menuIconNamed:@"backspace"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  [MGNetworkInterceptorViewController setRecording:YES clearFirst:YES];
                                              }]];
        if (hasEntries)
            [children addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_NETWORK_RESUME_RECORDING")
                                                    image:[MGAssetUtils menuIconNamed:@"play"]
                                               identifier:nil
                                                  handler:^(__unused UIAction *action) {
                                                      [MGNetworkInterceptorViewController setRecording:YES clearFirst:NO];
                                                  }]];
    }
    [children addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_NETWORK_SHOW")
                                            image:[MGAssetUtils menuIconNamed:@"list"]
                                       identifier:nil
                                          handler:^(__unused UIAction *action) {
                                              [MGNetworkInterceptorViewController present];
                                          }]];
    if (hasEntries) {
        UIAction *clear = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                              image:[MGAssetUtils menuIconNamed:@"trash"]
                                         identifier:nil
                                            handler:^(__unused UIAction *action) {
                                                MGNetworkInterceptorClear();
                                            }];
        clear.attributes = UIMenuElementAttributesDestructive;
        [children addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ clear ]]];
    }
    UIMenu *menu = [UIMenu menuWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_TITLE")
                                   image:[MGAssetUtils menuIconNamed:@"web"]
                              identifier:nil
                                 options:0
                                children:children];
    menu.subtitle = recording ? MGL(@"TOOLS_DEBUG_BUTTON_MENU_NETWORK_RECORDING") : nil;
    return menu;
}

static UIMenu *MGDebugInlineSection(NSArray<UIMenuElement *> *children) {
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:children];
}

static UIMenu *MGDebugSubmenu(NSString *title, NSString *icon, NSArray<UIMenuElement *> *children) {
    return [UIMenu menuWithTitle:title image:[MGAssetUtils menuIconNamed:icon] identifier:nil options:0 children:children];
}

// Top level: quick actions, then one submenu per tool, then button chrome.
static NSArray<UIMenuElement *> *MGDebugMenuElements(void) {
    UIAction *inspect = [UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_INSPECT")
                                            image:[MGAssetUtils menuIconNamed:@"search"]
                                       identifier:nil
                                          handler:^(__unused UIAction *action) {
                                              MGDebugBeginInspect();
                                          }];

    NSMutableArray<UIMenuElement *> *reports = [NSMutableArray array];
    [reports addObject:MGDebugReportAction(MGL(@"TOOLS_DEBUG_BUTTON_MENU_SCREEN_REPORT"), @"interface", @"Screen", ^NSString *(BOOL includeText) {
                 return MGDiagnosticsScreenReport(includeText);
             })];
    [reports addObject:MGDebugReportAction(MGL(@"TOOLS_DEBUG_BUTTON_MENU_VIEW_HIERARCHY"), @"duplicate", @"Hierarchy", ^NSString *(BOOL includeText) {
                 return MGDiagnosticsHierarchyReport(includeText);
             })];
#if MG_DEV
    // Captured after a delay so the keyboard, a sheet or a menu can be brought
    // up first: opening this menu dismisses whatever was presented.
    [reports addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_COLOR_REPORT")
                                           image:[MGAssetUtils menuIconNamed:@"palette"]
                                      identifier:nil
                                         handler:^(__unused UIAction *action) {
                                             dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                                 [[UIImpactFeedbackGenerator new] impactOccurred];
                                                 MGDebugShareReport(@"Colors", MGDiagnosticsColorReport());
                                             });
                                         }]];
#endif
    UIAction *includeText = [UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_INCLUDE_TEXT")
                                                image:[MGAssetUtils menuIconNamed:@"text"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  sMGDebugIncludeText = !sMGDebugIncludeText;
                                              }];
    includeText.state = sMGDebugIncludeText ? UIMenuElementStateOn : UIMenuElementStateOff;
    // The text toggle only affects reports, so it lives beside them.
    [reports addObject:MGDebugInlineSection(@[ includeText ])];

    NSMutableArray<UIMenuElement *> *tools = [NSMutableArray arrayWithObjects:inspect, MGDebugSubmenu(MGL(@"TOOLS_DEBUG_BUTTON_MENU_REPORTS"), @"logs", reports), nil];

    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];
    [tools addObject:MGDebugNetworkMenu()];
#if MG_DEV
    NSMutableArray<UIMenuElement *> *liquidGlass = [NSMutableArray arrayWithObject:[UIAction actionWithTitle:MGL(@"DEV_LG_GATES_TITLE")
                                                                                                         image:[MGAssetUtils menuIconNamed:@"slider"]
                                                                                                    identifier:nil
                                                                                                       handler:^(__unused UIAction *action) {
                                                                                                           [MGLiquidGlassGatesViewController present];
                                                                                                       }]];
    // A running Liquid Glass test asks its question first, at the top level.
    if (MGLiquidGlassBisectIsActive())
        [elements addObjectsFromArray:MGLiquidGlassBisectMenuElements()];
    else
        [liquidGlass addObjectsFromArray:MGLiquidGlassBisectMenuElements()];
    [tools addObject:MGDebugSubmenu(MGL(@"DEV_DEBUG_BUTTON_MENU_LIQUID_GLASS"), @"interface", liquidGlass)];
#endif

    NSMutableArray<UIMenuElement *> *chrome = [NSMutableArray array];
    if (MGFlexIsBundled() || MGFlexIsLoaded()) {
        [chrome addObject:[UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_OPEN_FLEX")
                                              image:[MGAssetUtils menuIconNamed:@"beaker"]
                                         identifier:nil
                                            handler:^(__unused UIAction *action) {
                                                MGFlexShowExplorer(@"debug_button");
                                            }]];
    }
    UIAction *hide = [UIAction actionWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_MENU_HIDE")
                                         image:[MGAssetUtils menuIconNamed:@"eye_off"]
                                    identifier:nil
                                       handler:^(__unused UIAction *action) {
                                           MGLog(@"Diagnostics", @"Debug button hidden from its menu");
                                           MGPreferenceSetObject(@NO, kMGPrefToolsDebugButton);
                                           MGDebugButtonRefresh();
                                       }];
    hide.attributes = UIMenuElementAttributesDestructive;
    [chrome addObject:hide];

    [elements addObject:MGDebugInlineSection(tools)];
    [elements addObject:MGDebugInlineSection(chrome)];
    return elements;
}

// MARK: - Button

@interface MGDebugButtonController : UIViewController
@end

@implementation MGDebugButtonController {
    UIButton *_button;
    CGPoint _dragStartTouch;
    CGPoint _dragStartOrigin;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    MGDebugMenuButton *button = [MGDebugMenuButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(0, 0, kMGDebugButtonSize, kMGDebugButtonSize);
    button.tintColor = UIColor.labelColor;
    button.accessibilityLabel = MGL(@"TOOLS_DEBUG_BUTTON_ACCESSIBILITY_LABEL");
    [button setImage:[MGAssetUtils menuIconNamed:@"beaker" pointSize:22] forState:UIControlStateNormal];
    if (!MGChipApplyStaticGlass(button, kMGDebugButtonSize / 2.0)) {
        UIVisualEffectView *material = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        material.frame = button.bounds;
        material.userInteractionEnabled = NO;
        material.layer.cornerRadius = kMGDebugButtonSize / 2.0;
        material.clipsToBounds = YES;
        [button insertSubview:material atIndex:0];
        button.materialView = material;
        button.layer.shadowColor = UIColor.blackColor.CGColor;
        button.layer.shadowOpacity = 0.18;
        button.layer.shadowRadius = 8;
        button.layer.shadowOffset = CGSizeMake(0, 2);
    }
    // Rebuilt on every open so the Include Text state and FLEX availability are current.
    button.menu = [UIMenu menuWithTitle:MGL(@"TOOLS_DEBUG_BUTTON_TITLE")
                               children:@[ [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
                                   completion(MGDebugMenuElements());
                               }] ]];
    button.showsMenuAsPrimaryAction = YES;
    // Keep the order as written; by default iOS reverses a menu that opens upward.
    if (@available(iOS 16.0, *))
        button.preferredMenuElementOrder = UIContextMenuConfigurationElementOrderFixed;
    [button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [self.view addSubview:button];
    _button = button;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // Placed once the window has its size, from the saved {side, vertical
    // center fraction}; defaults to the right edge, a little below the middle.
    if (_button.tag)
        return;
    _button.tag = 1;
    CGRect bounds = self.view.bounds;
    NSArray *position = MGPreferenceObjectForKey(kMGDebugButtonPositionKey);
    BOOL left = NO;
    CGFloat fraction = 0.62;
    if ([position isKindOfClass:NSArray.class] && position.count == 2) {
        left = [position[0] integerValue] == 0;
        fraction = MIN(MAX([position[1] doubleValue], 0.1), 0.9);
    }
    CGFloat x = left ? kMGDebugButtonMargin : CGRectGetWidth(bounds) - kMGDebugButtonSize - kMGDebugButtonMargin;
    _button.frame = CGRectMake(x, CGRectGetHeight(bounds) * fraction - kMGDebugButtonSize / 2.0, kMGDebugButtonSize, kMGDebugButtonSize);
}

- (void)drag:(UIPanGestureRecognizer *)pan {
    CGPoint touch = [pan locationInView:self.view];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _dragStartTouch = touch;
        _dragStartOrigin = _button.frame.origin;
        return;
    }
    CGRect frame = _button.frame;
    frame.origin = CGPointMake(_dragStartOrigin.x + touch.x - _dragStartTouch.x, _dragStartOrigin.y + touch.y - _dragStartTouch.y);
    if (pan.state == UIGestureRecognizerStateChanged) {
        _button.frame = frame;
        return;
    }
    // Rest against the nearer side, clear of the status bar and home indicator.
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    BOOL left = CGRectGetMidX(frame) < CGRectGetMidX(bounds);
    frame.origin.x = left ? kMGDebugButtonMargin : CGRectGetWidth(bounds) - kMGDebugButtonSize - kMGDebugButtonMargin;
    frame.origin.y = MIN(MAX(frame.origin.y, safe.top + kMGDebugButtonMargin),
                         CGRectGetHeight(bounds) - safe.bottom - kMGDebugButtonSize - kMGDebugButtonMargin);
    UIButton *button = _button;
    [UIView animateWithDuration:0.35
                          delay:0
         usingSpringWithDamping:0.8
          initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{
                         button.frame = frame;
                     }
                     completion:nil];
    MGPreferenceSetObject(@[ @(left ? 0 : 1), @(CGRectGetMidY(frame) / MAX(CGRectGetHeight(bounds), 1)) ], kMGDebugButtonPositionKey);
}
@end

static UIWindowScene *MGDebugActiveScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)scene;
    }
    return nil;
}

static void MGDebugButtonShow(UIWindowScene *scene) {
    MGDebugPassthroughWindow *window = [[MGDebugPassthroughWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    window.windowLevel = UIWindowLevelAlert + 150.0;
    window.backgroundColor = UIColor.clearColor;
    window.rootViewController = [MGDebugButtonController new];
    window.hidden = NO;
    sMGDebugButtonWindow = window;
}

void MGDebugButtonRefresh(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            MGDebugButtonRefresh();
        });
        return;
    }
    // A scene that activates later, or a toggle flipped before one exists,
    // gets the button on its next activation.
    static dispatch_once_t observeOnce;
    dispatch_once(&observeOnce, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
                                                        MGDebugButtonRefresh();
                                                    }];
        // Something outside MartyGram hiding the button's window brings it back
        // on the next turn, unless the preference was what turned it off.
        [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeHiddenNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) {
                                                        if (note.object != sMGDebugButtonWindow)
                                                            return;
                                                        dispatch_async(dispatch_get_main_queue(), ^{
                                                            MGDebugButtonRefresh();
                                                        });
                                                    }];
    });

    BOOL wanted = [MGUtils getBoolPref:kMGPrefToolsDebugButton];
#if MG_DEV
    // The test is answered from the button, so it shows while one runs.
    wanted = wanted || MGLiquidGlassBisectIsActive();
#endif
    if (!wanted) {
        if (sMGDebugButtonWindow)
            MGLog(@"Diagnostics", @"Debug button removed: preference is off");
        sMGDebugInspectWindow.hidden = YES;
        sMGDebugInspectWindow = nil;
        sMGDebugButtonWindow.hidden = YES;
        sMGDebugButtonWindow = nil;
        sMGDebugMenuVisible = NO;
        return;
    }
    // Rebuild a window that something else hid or whose scene went away; keeping
    // the stale one would leave the button gone until a relaunch.
    MGDebugPassthroughWindow *existing = sMGDebugButtonWindow;
    if (existing && !existing.hidden && existing.windowScene && existing.windowScene.activationState != UISceneActivationStateUnattached)
        return;
    if (existing) {
        MGLog(@"Diagnostics", @"Debug button rebuilt: window hidden=%d scene=%@", existing.hidden, existing.windowScene);
        existing.hidden = YES;
        sMGDebugButtonWindow = nil;
    }
    UIWindowScene *scene = MGDebugActiveScene();
    if (scene)
        MGDebugButtonShow(scene);
}

void MGInstallDebugButtonIfEnabled(void) {
    MGDebugButtonRefresh();
}
