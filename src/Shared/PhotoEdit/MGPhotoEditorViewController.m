#import "MGStrings.h"
#import "MGPhotoEditorViewController.h"
#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../UI/MGChipBar.h"
#import "../Crop/MGCropControlsView.h"
#import "../MediaTrim/MGTrimCrop.h"
#import "../UI/MGMediaChrome.h"
#import "../UI/MGMediaEditorChrome.h"

#pragma mark - Configuration

@implementation MGPhotoEditorDoneOption
+ (instancetype)optionWithTitle:(NSString *)title
                     identifier:(NSString *)identifier
                       iconName:(NSString *)iconName {
    MGPhotoEditorDoneOption *o = [self new];
    o.title = title;
    o.identifier = identifier;
    o.iconName = iconName;
    return o;
}
@end

@implementation MGPhotoEditorConfiguration

+ (instancetype)lockedSquareConfiguration {
    MGPhotoEditorConfiguration *c = [MGPhotoEditorConfiguration new];
    c.aspectMode = MGCropAspectModeLocked;
    c.confirmButtonTitle = MGL(@"PHOTO_EDIT_PHOTO_EDITOR_USE_TEXT");
    return c;
}

+ (instancetype)freeformConfiguration {
    MGPhotoEditorConfiguration *c = [MGPhotoEditorConfiguration new];
    c.aspectMode = MGCropAspectModeFreeform;
    c.confirmButtonTitle = MGL(@"SETTINGS_WHATS_NEW_DONE_TEXT");
    return c;
}

@end

// Width of the controls column when they sit beside the photo.
static const CGFloat kMGEditorSideControlsWidth = 300.0;

#pragma mark - Image helpers

// Bakes a fine rotation into a bitmap of the same pixel size: the picture turns
// about its centre and is scaled by the cover factor, so it fills the frame with
// no empty corners. The crop is then taken from this straightened bitmap, which
// is exactly what the canvas showed.
static UIImage *MGPhotoEditorStraightened(UIImage *image, CGFloat degrees) {
    if (!image.CGImage || fabs(degrees) < MGTrimCropStraightenEpsilon)
        return image;
    CGSize size = image.size;
    CGFloat cover = MGTrimCropStraightenCoverScale(size, degrees);
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = image.scale;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *output = [renderer imageWithActions:^(UIGraphicsImageRendererContext *rendererContext) {
        CGContextRef ctx = rendererContext.CGContext;
        CGContextTranslateCTM(ctx, size.width / 2.0, size.height / 2.0);
        CGContextRotateCTM(ctx, degrees * (CGFloat)M_PI / 180.0);
        CGContextScaleCTM(ctx, cover, cover);
        [image drawInRect:CGRectMake(-size.width / 2.0, -size.height / 2.0, size.width, size.height)];
    }];
    return output.CGImage ? output : image;
}

// Redraws to a straight (orientation-Up) bitmap so all crop math works in pixel
// space without worrying about EXIF orientation.
static UIImage *MGPhotoEditorNormalized(UIImage *image) {
    if (!image || image.imageOrientation == UIImageOrientationUp)
        return image;
    UIGraphicsBeginImageContextWithOptions(image.size, NO, image.scale);
    [image drawInRect:(CGRect){CGPointZero, image.size}];
    UIImage *normalized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return normalized ?: image;
}

// Bakes a 90° rotation (clockwise / counter-clockwise) into a fresh Up-oriented
// bitmap, keeping the crop pipeline rotation-agnostic.
static UIImage *MGPhotoEditorRotated(UIImage *image, BOOL clockwise) {
    if (!image.CGImage)
        return image;
    CGSize size = image.size;
    CGSize rotated = CGSizeMake(size.height, size.width);
    UIGraphicsBeginImageContextWithOptions(rotated, NO, image.scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return image;
    }
    CGContextTranslateCTM(ctx, rotated.width / 2.0, rotated.height / 2.0);
    CGContextRotateCTM(ctx, clockwise ? (M_PI / 2.0) : (-M_PI / 2.0));
    [image drawInRect:CGRectMake(-size.width / 2.0, -size.height / 2.0, size.width, size.height)];
    UIImage *output = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return output ?: image;
}

static UIImage *MGPhotoEditorFlipped(UIImage *image) {
    if (!image.CGImage)
        return image;
    CGSize size = image.size;
    UIGraphicsBeginImageContextWithOptions(size, NO, image.scale);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) {
        UIGraphicsEndImageContext();
        return image;
    }
    CGContextTranslateCTM(ctx, size.width, 0.0);
    CGContextScaleCTM(ctx, -1.0, 1.0);
    [image drawInRect:(CGRect){CGPointZero, size}];
    UIImage *output = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return output ?: image;
}

#pragma mark - Controller

@interface MGPhotoEditorViewController () <MGChipBarDelegate>
@end

@implementation MGPhotoEditorViewController {
    UIImage *_workingImage;          // normalized + baked rotations/flips
    CGFloat _straightenDegrees;      // fine rotation, applied on output
    MGCropCanvasView *_canvas;      // shared pan/zoom crop surface
    UIView *_contentHost;            // the canvas content; clips the turned photo
    UIImageView *_imageView;         // the photo, turned by the straighten angle
    MGCropControlsView *_controls;  // aspect chips or straighten ruler
    MGChipBar *_aspectChips;        // freeform only
    MGStraightenRulerView *_ruler;
    NSArray<NSLayoutConstraint *> *_bottomLayout;
    NSArray<NSLayoutConstraint *> *_sideLayout;
    BOOL _usesSideLayout;
    UIBarButtonItem *_cancelItem;
    BOOL _orientationEdited;         // rotated or flipped since opening (or the last Reset)
}

+ (instancetype)editorWithSourceImage:(UIImage *)image configuration:(MGPhotoEditorConfiguration *)configuration {
    MGPhotoEditorViewController *editor = [[self alloc] init];
    editor.configuration = configuration ?: [MGPhotoEditorConfiguration freeformConfiguration];
    editor.sourceImage = image;
    return editor;
}

+ (void)presentWithSourceImage:(UIImage *)image
                 configuration:(MGPhotoEditorConfiguration *)configuration
                          from:(UIViewController *)presenter
                    completion:(void (^)(UIImage *))completion {
    if (!image || !presenter)
        return;
    MGPhotoEditorViewController *editor = [self editorWithSourceImage:image configuration:configuration];
    editor.completion = completion;
    MGMediaEditorPresent(editor, presenter);
}

+ (void)openFromEditor:(UIViewController *)host
           sourceImage:(UIImage *)image
         configuration:(MGPhotoEditorConfiguration *)configuration
            completion:(void (^)(UIImage *))completion {
    if (!image || !host)
        return;
    MGPhotoEditorViewController *editor = [self editorWithSourceImage:image configuration:configuration];
    editor.completion = completion;
    MGMediaEditorOpenFromEditor(editor, host);
}

+ (void)presentWithSourceImage:(UIImage *)image
                 configuration:(MGPhotoEditorConfiguration *)configuration
                          from:(UIViewController *)presenter
         destinationCompletion:(void (^)(UIImage *, NSString *))destinationCompletion {
    if (!image || !presenter)
        return;
    MGPhotoEditorViewController *editor = [self editorWithSourceImage:image configuration:configuration];
    editor.destinationCompletion = destinationCompletion;
    MGMediaEditorPresent(editor, presenter);
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.configuration) {
        self.configuration = [MGPhotoEditorConfiguration freeformConfiguration];
    }
    self.title = MGL(@"ALERT_ACTION_EDIT");
    self.view.backgroundColor = [MGUtils MGColor_InstagramBackground] ?: [UIColor blackColor];

    _workingImage = MGPhotoEditorNormalized(self.sourceImage);

    [self setupChrome];
    [self setupCanvas];
    [self setupControls];
    [self setupLayouts];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Rotate, flip and Reset live in the native toolbar: Liquid Glass on iOS 26,
    // and on iPhone Duo the system moves it into the side column.
    [self.navigationController setToolbarHidden:NO animated:NO];
    MGMediaEditorConfigureCancelItem(_cancelItem, self);
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self applyLayoutForSize:self.view.bounds.size];
}

#pragma mark - Chrome

- (void)setupChrome {
    UIBarButtonItem *cancelItem = MGMediaChromeTopBarButtonItem(@"close", self, @selector(cancelTapped));
    cancelItem.accessibilityLabel = MGL(@"ALERT_ACTION_CANCEL");
    _cancelItem = cancelItem;
    // When the caller supplies destinations, Done is a menu (pick where to save
    // without dismissing first); otherwise it's a plain confirm that just returns
    // the edited image to the caller.
    UIBarButtonItem *doneItem;
    if (self.configuration.doneOptions.count > 0) {
        doneItem = MGMediaChromeTopBarMenuButtonItem(
            @"check", [self buildDoneMenu], self.configuration.confirmButtonTitle ?: MGL(@"SETTINGS_WHATS_NEW_DONE_TEXT"));
    } else {
        // An intermediate confirm is a plain, untinted button: only the final Done
        // of a flow gets the emphasized capsule and the blue glyph.
        BOOL intermediate = self.configuration.intermediateConfirm;
        doneItem = MGMediaChromeTopBarButtonItemWithStyle(
            @"check", self, @selector(confirmTapped),
            intermediate ? UIBarButtonItemStylePlain : UIBarButtonItemStyleDone,
            intermediate ? nil : [MGUtils MGColor_InstagramBlue],
            self.configuration.confirmButtonTitle ?: MGL(@"SETTINGS_WHATS_NEW_DONE_TEXT"));
    }
    self.navigationItem.hidesBackButton = YES;
    MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ cancelItem ]);
    MGMediaChromeSetTrailingTopBarItems(self.navigationItem, @[ doneItem ]);
}

- (void)setupCanvas {
    _canvas = [[MGCropCanvasView alloc] initWithFrame:CGRectZero];
    _canvas.translatesAutoresizingMaskIntoConstraints = NO;
    _canvas.aspectMode = self.configuration.aspectMode;
    _canvas.lockedAspectRatio = 1.0;
    _canvas.aspect = MGCropAspectFreeform;
    [self.view addSubview:_canvas];

    // The canvas zooms and pans its content view by its own transform, so the
    // straighten turn goes on a child: the host keeps the photo's size and
    // clips the turned photo to it.
    _contentHost = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, _workingImage.size}];
    _contentHost.clipsToBounds = YES;
    _contentHost.backgroundColor = [UIColor blackColor];
    _imageView = [[UIImageView alloc] initWithImage:_workingImage];
    _imageView.contentMode = UIViewContentModeScaleAspectFill;
    [_contentHost addSubview:_imageView];
    [self layoutStraightenedImage];
    [_canvas setContentView:_contentHost contentSize:_workingImage.size];
}

- (void)setupControls {
    _controls = [[MGCropControlsView alloc] initWithAspectChips:(self.configuration.aspectMode == MGCropAspectModeFreeform)];
    _controls.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_controls];
    _aspectChips = _controls.aspectChips;
    _aspectChips.delegate = self;
    _ruler = _controls.ruler;
    [_ruler addTarget:self action:@selector(rulerChanged) forControlEvents:UIControlEventValueChanged];
    [_ruler addTarget:self action:@selector(rulerBegan) forControlEvents:UIControlEventEditingDidBegin];
    [_ruler addTarget:self action:@selector(rulerEnded) forControlEvents:UIControlEventEditingDidEnd];

    // Every tool is a glyph in the native toolbar: on iPhone Duo the toolbar
    // becomes a vertical column, which only lays out icon items.
    NSArray<UIBarButtonItem *> *tools = MGCropMakeToolBarItems(self, @selector(rotateLeftTapped), @selector(flipTapped),
                                                                 @selector(rotateRightTapped));
    UIBarButtonItem *reset = MGMediaChromeBottomBarButtonItem(@"arrow_ccw", MGL(@"ALERT_ACTION_RESET"), self, @selector(resetTapped));
    NSMutableArray<NSArray<UIBarButtonItem *> *> *groups = [NSMutableArray array];
    if (_controls.switchItem)
        [groups addObject:@[ _controls.switchItem ]];
    [groups addObject:tools];
    [groups addObject:@[ reset ]];
    self.toolbarItems = MGMediaChromeBottomToolbarItemsWithGroups(groups);
}

// Two arrangements, picked from the size classes: under the photo on a tall
// display, in a column beside it on a short or wide one (landscape, iPhone Duo).
- (void)setupLayouts {
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_canvas.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [_canvas.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
    ]];
    _bottomLayout = @[
        [_canvas.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_canvas.bottomAnchor constraintEqualToAnchor:_controls.topAnchor constant:-8.0],
        [_controls.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_controls.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_controls.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0],
    ];
    _sideLayout = @[
        [_canvas.trailingAnchor constraintEqualToAnchor:_controls.leadingAnchor constant:-12.0],
        [_canvas.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [_controls.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12.0],
        [_controls.widthAnchor constraintEqualToConstant:kMGEditorSideControlsWidth],
        [_controls.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
    ];
    _usesSideLayout = MGMediaEditorPrefersSideControls(self.traitCollection, self.view.bounds.size);
    [NSLayoutConstraint activateConstraints:_usesSideLayout ? _sideLayout : _bottomLayout];
}

- (void)applyLayoutForSize:(CGSize)size {
    BOOL side = MGMediaEditorPrefersSideControls(self.traitCollection, size);
    if (side == _usesSideLayout)
        return;
    _usesSideLayout = side;
    [NSLayoutConstraint deactivateConstraints:side ? _bottomLayout : _sideLayout];
    [NSLayoutConstraint activateConstraints:side ? _sideLayout : _bottomLayout];
}

#pragma mark - MGChipBarDelegate (aspect)

- (void)chipBar:(__unused MGChipBar *)bar didSelectIndex:(NSInteger)index {
    if (index < 0 || index >= MGCropAspectPresetCount())
        return;
    _canvas.aspect = MGCropAspectPresetAtIndex(index);
}

#pragma mark - Straighten

- (void)layoutStraightenedImage {
    CGSize size = _workingImage.size;
    _contentHost.bounds = (CGRect){CGPointZero, size};
    _imageView.transform = CGAffineTransformIdentity;
    _imageView.bounds = (CGRect){CGPointZero, size};
    _imageView.center = CGPointMake(size.width / 2.0, size.height / 2.0);
    CGFloat cover = MGTrimCropStraightenCoverScale(size, _straightenDegrees);
    CGAffineTransform t = CGAffineTransformMakeRotation(_straightenDegrees * (CGFloat)M_PI / 180.0);
    _imageView.transform = CGAffineTransformScale(t, cover, cover);
}

- (void)rulerBegan {
    [_canvas setGridVisible:YES];
}

- (void)rulerChanged {
    _straightenDegrees = _ruler.value;
    [self layoutStraightenedImage];
}

- (void)rulerEnded {
    [_canvas setGridVisible:NO];
}

#pragma mark - Rotate / flip / reset

- (void)rotateLeftTapped {
    [self applyTransform:^{
        self->_workingImage = MGPhotoEditorRotated(self->_workingImage, NO);
    }];
}
- (void)rotateRightTapped {
    [self applyTransform:^{
        self->_workingImage = MGPhotoEditorRotated(self->_workingImage, YES);
    }];
}
- (void)flipTapped {
    [self applyTransform:^{
        self->_workingImage = MGPhotoEditorFlipped(self->_workingImage);
    }];
}

// Rotate/flip re-bake the bitmap, so the canvas is handed the new dimensions and
// re-fits its crop around them. The straighten angle carries over.
- (void)applyTransform:(void (^)(void))mutate {
    mutate();
    _orientationEdited = YES;
    _imageView.image = _workingImage;
    [self layoutStraightenedImage];
    [_canvas setContentSize:_workingImage.size];
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [fb impactOccurred];
}

- (void)resetTapped {
    _orientationEdited = NO;
    _workingImage = MGPhotoEditorNormalized(self.sourceImage);
    _straightenDegrees = 0.0;
    _ruler.value = 0.0;
    _imageView.image = _workingImage;
    [self layoutStraightenedImage];
    if (_aspectChips) {
        _aspectChips.selectedIndex = 0;
        _canvas.aspect = MGCropAspectFreeform;
    }
    [_canvas setContentSize:_workingImage.size];
    [_canvas resetCrop];
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [fb impactOccurred];
}

#pragma mark - Output

- (UIImage *)editedImage {
    UIImage *source = MGPhotoEditorStraightened(_workingImage, _straightenDegrees);
    if (!source.CGImage)
        return source;
    CGRect normalizedCrop = _canvas.normalizedCropRect;
    if (CGRectIsEmpty(normalizedCrop) || CGRectIsNull(normalizedCrop))
        return source;

    UIImage *normalized = source;
    if (source.imageOrientation != UIImageOrientationUp) {
        UIGraphicsBeginImageContextWithOptions(source.size, YES, source.scale);
        [source drawInRect:(CGRect){CGPointZero, source.size}];
        normalized = UIGraphicsGetImageFromCurrentImageContext() ?: source;
        UIGraphicsEndImageContext();
    }
    if (!normalized.CGImage)
        return source;

    CGFloat pixelWidth = (CGFloat)CGImageGetWidth(normalized.CGImage);
    CGFloat pixelHeight = (CGFloat)CGImageGetHeight(normalized.CGImage);
    CGRect pixelRect = CGRectMake(normalizedCrop.origin.x * pixelWidth,
                                  normalizedCrop.origin.y * pixelHeight,
                                  normalizedCrop.size.width * pixelWidth,
                                  normalizedCrop.size.height * pixelHeight);
    CGRect pixelBounds = CGRectMake(0.0, 0.0, pixelWidth, pixelHeight);
    pixelRect = CGRectIntersection(CGRectIntegral(pixelRect), pixelBounds);
    if (CGRectIsEmpty(pixelRect) || CGRectIsNull(pixelRect))
        return normalized;

    CGImageRef cropped = CGImageCreateWithImageInRect(normalized.CGImage, pixelRect);
    if (!cropped)
        return normalized;
    UIImage *output = [UIImage imageWithCGImage:cropped scale:normalized.scale orientation:UIImageOrientationUp];
    CGImageRelease(cropped);
    return output.CGImage ? output : normalized;
}

#pragma mark - Confirm / cancel

- (BOOL)hasChanges {
    return _orientationEdited || fabs(_straightenDegrees) >= MGTrimCropStraightenEpsilon || _canvas.userAdjusted ||
           (_aspectChips && _canvas.aspect != MGCropAspectFreeform);
}

- (void)cancelTapped {
    __weak typeof(self) weakSelf = self;
    MGMediaEditorConfirmDiscard(self, [self hasChanges], ^{
        [weakSelf closeWithoutSaving];
    });
}

- (void)closeWithoutSaving {
    // In destination-menu mode, signal the cancel as a nil image so the caller
    // (which retains itself across the async flow) can release. Plain-confirm
    // callers documented that `completion` is not called on cancel, so leave it.
    void (^destinationCompletion)(UIImage *, NSString *) = [self.destinationCompletion copy];
    MGMediaEditorClose(self, ^{
        if (destinationCompletion)
            destinationCompletion(nil, nil);
    });
}

- (void)confirmTapped {
    UIImage *image = [self editedImage];
    void (^completion)(UIImage *) = [self.completion copy];
    MGMediaEditorClose(self, ^{
        if (completion && image)
            completion(image);
    });
}

- (UIMenu *)buildDoneMenu {
    NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    for (MGPhotoEditorDoneOption *option in self.configuration.doneOptions) {
        NSString *identifier = option.identifier;
        UIImage *image = option.iconName.length > 0
                             ? [MGAssetUtils menuIconNamed:option.iconName]
                             : nil;
        UIAction *action = [UIAction actionWithTitle:option.title
                                               image:image
                                          identifier:nil
                                             handler:^(__unused UIAction *a) {
                                                 [weakSelf finishWithDestinationTag:identifier];
                                             }];
        [children addObject:action];
    }
    return [UIMenu menuWithTitle:@"" children:children];
}

- (void)finishWithDestinationTag:(NSString *)destinationTag {
    UIImage *image = [self editedImage];
    void (^completion)(UIImage *, NSString *) = [self.destinationCompletion copy];
    MGMediaEditorClose(self, ^{
        if (completion && image)
            completion(image, destinationTag);
    });
}

@end
