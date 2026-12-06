#import "MGStrings.h"
#import "MGDeletedMessagesSenderCell.h"
#import "../../../AssetUtils.h"
#import "../../../Utils.h"
#import "MGDeletedMessagesAvatarView.h"
#import "MGDeletedMessagesDate.h"
#import "../../../Shared/UI/MGFont.h"

NSString *const MGDeletedMessagesSenderCellReuseID = @"MGDeletedMessagesSenderCell";

static CGFloat const kMGAvatarSize = 52.0;

static NSString *MGDeletedMessagesSenderPreview(MGDeletedMessageGroup *group);

@interface MGDeletedMessagesSenderCell ()
@property (nonatomic, strong) MGDeletedMessagesAvatarView *avatarView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIImageView *pinBadge;
@property (nonatomic, strong) UIImageView *previewIcon;
@property (nonatomic, strong) UILabel *previewLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UIStackView *previewRow;
@end

@implementation MGDeletedMessagesSenderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.backgroundColor = [MGUtils MGColor_InstagramBackground];
        self.selectedBackgroundView = [UIView new];
        self.selectedBackgroundView.backgroundColor = [MGUtils MGColor_ListRowPressedOverlay];

        _avatarView = [[MGDeletedMessagesAvatarView alloc] initWithFrame:CGRectZero];
        _avatarView.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_avatarView];

        _nameLabel = [UILabel new];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold] to:_nameLabel];
        _nameLabel.textColor = [MGUtils MGColor_InstagramPrimaryText];
        [_nameLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

        _pinBadge = [UIImageView new];
        _pinBadge.translatesAutoresizingMaskIntoConstraints = NO;
        _pinBadge.contentMode = UIViewContentModeScaleAspectFit;
        _pinBadge.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        _pinBadge.image = [MGAssetUtils instagramIconNamed:@"pin_filled" pointSize:12.0 renderingMode:UIImageRenderingModeAlwaysTemplate];
        _pinBadge.hidden = YES;
        [_pinBadge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UIStackView *nameRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _nameLabel, _pinBadge ]];
        nameRow.translatesAutoresizingMaskIntoConstraints = NO;
        nameRow.axis = UILayoutConstraintAxisHorizontal;
        nameRow.alignment = UIStackViewAlignmentCenter;
        nameRow.spacing = 5.0;
        [self.contentView addSubview:nameRow];

        _previewIcon = [UIImageView new];
        _previewIcon.translatesAutoresizingMaskIntoConstraints = NO;
        _previewIcon.contentMode = UIViewContentModeScaleAspectFit;
        _previewIcon.tintColor = [MGUtils MGColor_InstagramSecondaryText];
        [_previewIcon setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [NSLayoutConstraint activateConstraints:@[
            [_previewIcon.widthAnchor constraintEqualToConstant:14.0],
            [_previewIcon.heightAnchor constraintEqualToConstant:14.0],
        ]];

        _previewLabel = [UILabel new];
        _previewLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleFootnote] to:_previewLabel];
        _previewLabel.textColor = [MGUtils MGColor_InstagramSecondaryText];

        _previewRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _previewIcon, _previewLabel ]];
        _previewRow.translatesAutoresizingMaskIntoConstraints = NO;
        _previewRow.axis = UILayoutConstraintAxisHorizontal;
        _previewRow.alignment = UIStackViewAlignmentCenter;
        _previewRow.spacing = 5.0;
        [self.contentView addSubview:_previewRow];

        _timeLabel = [UILabel new];
        _timeLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [MGFont apply:[MGFont fontForStyle:MGFontStyleCaption1] to:_timeLabel];
        _timeLabel.textColor = [MGUtils MGColor_InstagramTertiaryText];
        _timeLabel.textAlignment = NSTextAlignmentRight;
        [_timeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_timeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [self.contentView addSubview:_timeLabel];

        [NSLayoutConstraint activateConstraints:@[
            [_avatarView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor
                                                      constant:16.0],
            [_avatarView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_avatarView.widthAnchor constraintEqualToConstant:kMGAvatarSize],
            [_avatarView.heightAnchor constraintEqualToConstant:kMGAvatarSize],

            [nameRow.leadingAnchor constraintEqualToAnchor:_avatarView.trailingAnchor
                                                  constant:12.0],
            [nameRow.topAnchor constraintEqualToAnchor:_avatarView.topAnchor
                                              constant:4.0],
            [nameRow.trailingAnchor constraintLessThanOrEqualToAnchor:_timeLabel.leadingAnchor
                                                             constant:-8.0],

            [_previewRow.leadingAnchor constraintEqualToAnchor:nameRow.leadingAnchor],
            [_previewRow.topAnchor constraintEqualToAnchor:nameRow.bottomAnchor
                                                  constant:3.0],
            [_previewRow.trailingAnchor constraintLessThanOrEqualToAnchor:_timeLabel.leadingAnchor
                                                                 constant:-8.0],

            [_timeLabel.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor
                                                      constant:-16.0],
            [_timeLabel.topAnchor constraintEqualToAnchor:nameRow.topAnchor],
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [self.avatarView prepareForReuse];
}

- (void)configureWithGroup:(MGDeletedMessageGroup *)group {
    self.nameLabel.text = group.displayName;
    self.pinBadge.hidden = !group.isPinned;

    MGDeletedMessage *latest = group.latest;
    NSString *previewSymbol = latest.kind == MGDeletedMessageKindShare
                                  ? MGDeletedMessageShareSubtypeSymbol(latest.shareSubtype)
                                  : MGDeletedMessageKindSymbolFilled(latest.kind, YES);
    self.previewIcon.image = [MGAssetUtils instagramIconNamed:previewSymbol
                                                     pointSize:14.0
                                                 renderingMode:UIImageRenderingModeAlwaysTemplate];
    self.previewLabel.text = MGDeletedMessagesSenderPreview(group);
    self.timeLabel.text = [MGDeletedMessagesDate stringForDate:group.lastDeletedAt];

    self.avatarView.alpha = group.isBlocked ? 0.4 : 1.0;
    self.nameLabel.alpha = group.isBlocked ? 0.5 : 1.0;
    self.previewRow.alpha = group.isBlocked ? 0.5 : 1.0;

    if (group.isGroup) {
        [self.avatarView configureAsGroupWithThreadId:group.threadId photoURL:group.threadPhotoURL];
    } else {
        [self.avatarView configureWithPK:group.senderPk urlString:group.senderProfilePicURL];
    }
}

// Latest message preview: text body when present, otherwise a kind label plus
// a count suffix when the sender has more than one unsent message.
static NSString *MGDeletedMessagesSenderPreview(MGDeletedMessageGroup *group) {
    MGDeletedMessage *latest = group.latest;
    NSString *body = nil;
    if (latest.kind == MGDeletedMessageKindShare) {
        // "Reel • @author" / "Post • caption" so shares read by type at a glance.
        NSString *type = MGDeletedMessageShareSubtypeName(latest.shareSubtype);
        NSString *detail = latest.shareAuthor.length ? latest.shareAuthor : MGDeletedMessageDisplayBody(latest);
        body = detail.length ? [NSString stringWithFormat:@"%@ • %@", type, detail] : type;
    } else {
        body = MGDeletedMessageDisplayBody(latest);
    }
    if (!body.length)
        body = MGDeletedMessageKindLocalizedName(latest.kind);

    body = [body stringByReplacingOccurrencesOfString:@"\n" withString:@" "];

    // In a group, lead with who sent the latest unsent message.
    if (group.isGroup) {
        NSString *who = latest.senderUsername.length ? latest.senderUsername
                                                     : (latest.senderFullName.length ? latest.senderFullName : nil);
        if (who.length)
            body = [NSString stringWithFormat:@"%@: %@", who, body];
    }

    if (group.count > 1) {
        return [NSString stringWithFormat:MGL(@"MESSAGES_DELETED_MESSAGES_SENDER_CELL_VALUE_VALUE_UNSENT_FORMAT"), body, (unsigned long)group.count];
    }
    return body;
}

@end
