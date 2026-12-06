#import "MGStrings.h"
#import "MGGallerySortViewController.h"
#import "../../AssetUtils.h"
#import "../../Utils.h"
#import "../UI/MGFont.h"

static NSString *MGGallerySortResourceSymbol(MGGallerySortMode mode) {
    switch (mode) {
    case MGGallerySortModeDateAddedDesc:
    case MGGallerySortModeDateAddedAsc:
        return @"calendar";
    case MGGallerySortModeNameAsc:
    case MGGallerySortModeNameDesc:
        return @"text";
    case MGGallerySortModeSizeDesc:
        return @"size_large";
    case MGGallerySortModeSizeAsc:
        return @"size_small";
    case MGGallerySortModeTypeAsc:
    case MGGallerySortModeTypeDesc:
        return @"photo_gallery";
    }
    return @"sort";
}

@interface MGGallerySortChip : UIButton
@property (nonatomic, assign) MGGallerySortMode mode;
@property (nonatomic, assign) BOOL selectedChip;
- (void)updateChipAppearance;
@end

@implementation MGGallerySortChip

- (instancetype)initWithMode:(MGGallerySortMode)mode {
    if ((self = [super initWithFrame:CGRectZero])) {
        _mode = mode;
        self.layer.cornerRadius = 12;
        self.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightMedium] to:self.titleLabel];
        self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self updateChipAppearance];
    }
    return self;
}

- (void)setSelectedChip:(BOOL)selectedChip {
    _selectedChip = selectedChip;
    [self updateChipAppearance];
}

- (void)updateChipAppearance {
    if (self.selectedChip) {
        self.backgroundColor = [[MGUtils MGColor_InstagramBlue] colorWithAlphaComponent:0.18];
        self.tintColor = [MGUtils MGColor_InstagramBlue];
        [self setTitleColor:[MGUtils MGColor_InstagramPrimaryText] forState:UIControlStateNormal];
    } else {
        self.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
        self.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        [self setTitleColor:[MGUtils MGColor_InstagramPrimaryText] forState:UIControlStateNormal];
    }
}

@end

@interface MGGallerySortViewController ()
@property (nonatomic, strong) NSMutableArray<MGGallerySortChip *> *sortChips;
@property (nonatomic, strong) NSMutableArray<UIButton *> *groupChips;
@property (nonatomic, strong) UIStackView *contentStack;
@end

@implementation MGGallerySortViewController

+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForMode:(MGGallerySortMode)mode {
    return [self sortDescriptorsForMode:mode groupByMediaType:NO];
}

+ (NSArray<NSSortDescriptor *> *)sortDescriptorsForMode:(MGGallerySortMode)mode groupByMediaType:(BOOL)groupByMediaType {
    NSMutableArray<NSSortDescriptor *> *descriptors = [NSMutableArray array];
    if (groupByMediaType || mode == MGGallerySortModeTypeAsc || mode == MGGallerySortModeTypeDesc) {
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"mediaType" ascending:YES]];
    }

    switch (mode) {
    case MGGallerySortModeDateAddedDesc:
    case MGGallerySortModeTypeAsc:
    case MGGallerySortModeTypeDesc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"dateAdded" ascending:NO]];
        break;
    case MGGallerySortModeDateAddedAsc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"dateAdded" ascending:YES]];
        break;
    case MGGallerySortModeNameAsc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"relativePath" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)]];
        break;
    case MGGallerySortModeNameDesc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"relativePath" ascending:NO selector:@selector(localizedCaseInsensitiveCompare:)]];
        break;
    case MGGallerySortModeSizeDesc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"fileSize" ascending:NO]];
        break;
    case MGGallerySortModeSizeAsc:
        [descriptors addObject:[NSSortDescriptor sortDescriptorWithKey:@"fileSize" ascending:YES]];
        break;
    }
    return descriptors.count ? descriptors : @[ [NSSortDescriptor sortDescriptorWithKey:@"dateAdded" ascending:NO] ];
}

+ (NSString *)labelForMode:(MGGallerySortMode)mode {
    switch (mode) {
    case MGGallerySortModeDateAddedDesc:
        return MGL(@"GALLERY_GALLERY_SORT_NEWEST_FIRST_TEXT");
    case MGGallerySortModeDateAddedAsc:
        return MGL(@"GALLERY_GALLERY_SORT_OLDEST_FIRST_TEXT");
    case MGGallerySortModeNameAsc:
        return MGL(@"GALLERY_GALLERY_SORT_NAME_Z_TEXT");
    case MGGallerySortModeNameDesc:
        return MGL(@"GALLERY_SORT_NAME_DESCENDING_TITLE");
    case MGGallerySortModeSizeDesc:
        return MGL(@"GALLERY_GALLERY_SORT_LARGEST_FIRST_TEXT");
    case MGGallerySortModeSizeAsc:
        return MGL(@"GALLERY_GALLERY_SORT_SMALLEST_FIRST_TEXT");
    case MGGallerySortModeTypeAsc:
    case MGGallerySortModeTypeDesc:
        return MGL(@"GALLERY_GALLERY_SORT_NEWEST_FIRST_TEXT");
    }
    return MGL(@"GALLERY_GALLERY_SORT_NEWEST_FIRST_TEXT");
}

- (instancetype)init {
    if ((self = [super init])) {
        _sortChips = [NSMutableArray new];
        _groupChips = [NSMutableArray new];
        _currentSortMode = MGGallerySortModeDateAddedDesc;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [MGUtils MGColor_InstagramBackground];
    [self setupNavigationBar];
    [self setupContent];
}

- (void)setupNavigationBar {
    self.title = MGL(@"MENU_SORT");
}

// Height the content needs at `width`: the stack's fitting height plus its top
// (14) and bottom (12) margins. Excludes the nav bar and bottom safe area, which
// the presenter adds.
- (CGFloat)mgContentHeightForWidth:(CGFloat)width {
    if (!self.contentStack) {
        [self loadViewIfNeeded];
    }
    CGFloat innerWidth = MAX(0.0, width - 40.0); // 20pt leading + 20pt trailing
    CGFloat stackHeight = [self.contentStack systemLayoutSizeFittingSize:CGSizeMake(innerWidth, 0.0)
                                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel]
                              .height;
    return 14.0 + stackHeight + 12.0;
}

- (void)setupContent {
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    self.contentStack = stack;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor
                                        constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor
                                            constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor
                                             constant:-20],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor
                                                     constant:-20],
    ]];

    [stack addArrangedSubview:[self sectionTitle:MGL(@"GALLERY_GALLERY_SORT_ORDER_TEXT")]];
    NSArray<NSArray<NSNumber *> *> *rows = @[
        @[ @(MGGallerySortModeDateAddedDesc), @(MGGallerySortModeDateAddedAsc) ],
        @[ @(MGGallerySortModeNameAsc), @(MGGallerySortModeNameDesc) ],
        @[ @(MGGallerySortModeSizeDesc), @(MGGallerySortModeSizeAsc) ],
    ];

    for (NSInteger i = 0; i < rows.count; i++) {
        UIStackView *row = [[UIStackView alloc] init];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.spacing = 10;
        row.distribution = UIStackViewDistributionFillEqually;

        for (NSNumber *modeNum in rows[i]) {
            MGGallerySortMode mode = (MGGallerySortMode)modeNum.integerValue;
            MGGallerySortChip *chip = [[MGGallerySortChip alloc] initWithMode:mode];
            [chip setTitle:[MGGallerySortViewController labelForMode:mode] forState:UIControlStateNormal];
            UIImage *icon = [MGAssetUtils instagramIconNamed:MGGallerySortResourceSymbol(mode) pointSize:14.0];
            [chip setImage:icon forState:UIControlStateNormal];
            chip.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
            chip.selectedChip = (mode == self.currentSortMode);
            [chip addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
            [chip.heightAnchor constraintEqualToConstant:44].active = YES;
            [row addArrangedSubview:chip];
            [self.sortChips addObject:chip];
        }
        [stack addArrangedSubview:row];
    }

    [stack addArrangedSubview:[self sectionTitle:MGL(@"GALLERY_GALLERY_SORT_GROUPING_TEXT")]];
    UIStackView *groupRow = [[UIStackView alloc] init];
    groupRow.axis = UILayoutConstraintAxisHorizontal;
    groupRow.spacing = 10;
    groupRow.distribution = UIStackViewDistributionFillEqually;
    [groupRow addArrangedSubview:[self groupChipWithTitle:MGL(@"SETTINGS_TOPIC_SETTINGS_SUPPORT_NONE_TEXT") icon:@"circle_off" selected:!self.currentGroupByMediaType tag:0]];
    [groupRow addArrangedSubview:[self groupChipWithTitle:MGL(@"GALLERY_GALLERY_SORT_MEDIA_TYPE_TEXT") icon:@"photo_gallery" selected:self.currentGroupByMediaType tag:1]];
    [stack addArrangedSubview:groupRow];
}

- (UILabel *)sectionTitle:(NSString *)title {
    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleCaption1 weight:UIFontWeightSemibold] to:label];
    label.textColor = [MGUtils MGColor_InstagramSecondaryText];
    return label;
}

- (UIButton *)groupChipWithTitle:(NSString *)title icon:(NSString *)icon selected:(BOOL)selected tag:(NSInteger)tag {
    UIButton *chip = [UIButton buttonWithType:UIButtonTypeSystem];
    chip.tag = tag;
    chip.layer.cornerRadius = 12;
    chip.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightMedium] to:chip.titleLabel];
    chip.titleLabel.adjustsFontSizeToFitWidth = YES;
    chip.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    chip.titleLabel.minimumScaleFactor = 0.78;
    [chip setTitle:title forState:UIControlStateNormal];
    [chip setImage:[MGAssetUtils instagramIconNamed:icon pointSize:14.0] forState:UIControlStateNormal];
    chip.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
    [chip.heightAnchor constraintEqualToConstant:44].active = YES;
    [chip addTarget:self action:@selector(groupChipTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.groupChips addObject:chip];
    [self updateGroupChip:chip selected:selected];
    return chip;
}

- (void)updateGroupChip:(UIButton *)chip selected:(BOOL)selected {
    if (selected) {
        chip.backgroundColor = [[MGUtils MGColor_InstagramBlue] colorWithAlphaComponent:0.18];
        chip.tintColor = [MGUtils MGColor_InstagramBlue];
        [chip setTitleColor:[MGUtils MGColor_InstagramPrimaryText] forState:UIControlStateNormal];
    } else {
        chip.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
        chip.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        [chip setTitleColor:[MGUtils MGColor_InstagramPrimaryText] forState:UIControlStateNormal];
    }
}

- (void)chipTapped:(MGGallerySortChip *)chip {
    self.currentSortMode = chip.mode;
    for (MGGallerySortChip *c in self.sortChips)
        c.selectedChip = (c.mode == chip.mode);
    if ([self.delegate respondsToSelector:@selector(sortController:didSelectSortMode:groupByMediaType:)]) {
        [self.delegate sortController:self didSelectSortMode:self.currentSortMode groupByMediaType:self.currentGroupByMediaType];
    }
    [self dismissController];
}

- (void)groupChipTapped:(UIButton *)chip {
    self.currentGroupByMediaType = chip.tag == 1;
    for (UIButton *c in self.groupChips)
        [self updateGroupChip:c selected:(c.tag == chip.tag)];
    if ([self.delegate respondsToSelector:@selector(sortController:didSelectSortMode:groupByMediaType:)]) {
        [self.delegate sortController:self didSelectSortMode:self.currentSortMode groupByMediaType:self.currentGroupByMediaType];
    }
    [self dismissController];
}

- (void)dismissController {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
