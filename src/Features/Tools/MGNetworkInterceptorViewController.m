#import "MGNetworkInterceptorViewController.h"

#import "MGStrings.h"
#import "MGNetworkInterceptor.h"
#import "../../AssetUtils.h"
#import "../../Shared/UI/MGChipBar.h"
#import "../../Shared/UI/MGMediaChrome.h"
#import "../../Shared/UI/MGNotificationCenter.h"
#import "../../Utils.h"
#import "../../Shared/UI/MGFont.h"

typedef NS_ENUM(NSInteger, MGNetworkScope) {
    MGNetworkScopeAll,
    MGNetworkScopeAPI,
    MGNetworkScopeGraphQL,
    MGNetworkScopeMedia,
    MGNetworkScopeErrors,
};

static NSString *MGNetworkByteString(long long bytes) {
    return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *MGNetworkDurationString(NSTimeInterval duration) {
    NSMeasurement *measurement = [[NSMeasurement alloc] initWithDoubleValue:round(duration * 1000.0)
                                                                       unit:NSUnitDuration.milliseconds];
    static NSMeasurementFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSMeasurementFormatter new];
        formatter.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
        formatter.unitStyle = NSFormattingUnitStyleShort;
        formatter.numberFormatter.maximumFractionDigits = 0;
    });
    return [formatter stringFromMeasurement:measurement];
}

static NSString *MGNetworkTimeString(NSDate *date) {
    static NSDateFormatter *formatter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [NSDateFormatter new];
        [formatter setLocalizedDateFormatFromTemplate:@"HHmmss"];
    });
    return date ? [formatter stringFromDate:date] : @"";
}

static BOOL MGNetworkEntryIsError(MGNetworkEntry *entry) {
    return entry.state == MGNetworkEntryStateFailed || entry.statusCode >= 400;
}

static NSString *MGNetworkStatusString(MGNetworkEntry *entry) {
    if (entry.state == MGNetworkEntryStateFailed && entry.statusCode == 0)
        return MGL(@"TOOLS_NETWORK_INTERCEPTOR_STATUS_FAILED");
    if (entry.statusCode > 0)
        return [NSString stringWithFormat:@"%ld", (long)entry.statusCode];
    return MGL(@"TOOLS_NETWORK_INTERCEPTOR_STATUS_PENDING");
}

// Readable rendering of a request body: form parameters one per line, with any
// JSON value (GraphQL variables, signed_body payloads) pretty-printed in place.
static NSString *MGNetworkReadableRequestBody(MGNetworkEntry *entry) {
    NSData *body = entry.requestBody;
    if (body.length == 0)
        return nil;
    NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    BOOL looksLikeForm = text.length > 0 && ![text hasPrefix:@"{"] && ![text hasPrefix:@"["] &&
                         [text rangeOfString:@"="].location != NSNotFound && [text rangeOfString:@"\n"].location == NSNotFound;
    if (!looksLikeForm)
        return MGNetworkInterceptorReadableBody(body);

    NSMutableString *out = [NSMutableString string];
    for (NSString *component in [text componentsSeparatedByString:@"&"]) {
        if (component.length == 0)
            continue;
        NSRange equals = [component rangeOfString:@"="];
        NSString *rawKey = equals.location == NSNotFound ? component : [component substringToIndex:equals.location];
        NSString *rawValue = equals.location == NSNotFound ? @"" : [component substringFromIndex:equals.location + 1];
        NSString *key = [[rawKey stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding] ?: rawKey;
        NSString *value = [[rawValue stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding] ?: rawValue;

        NSString *prefix = @"";
        NSString *json = value;
        // signed_body is "SIGNATURE.<json>".
        NSRange dot = [value rangeOfString:@"."];
        if (dot.location != NSNotFound && dot.location < 80 && value.length > dot.location + 1 &&
            ([value characterAtIndex:dot.location + 1] == '{' || [value characterAtIndex:dot.location + 1] == '[')) {
            prefix = [value substringToIndex:dot.location + 1];
            json = [value substringFromIndex:dot.location + 1];
        }
        NSString *pretty = nil;
        if ([json hasPrefix:@"{"] || [json hasPrefix:@"["])
            pretty = MGNetworkInterceptorReadableBody([json dataUsingEncoding:NSUTF8StringEncoding]);
        if (pretty)
            [out appendFormat:@"%@ = %@\n%@\n", key, prefix, pretty];
        else
            [out appendFormat:@"%@ = %@\n", key, value];
    }
    return out;
}

static NSString *MGNetworkHeaderBlock(NSDictionary<NSString *, NSString *> *headers) {
    if (headers.count == 0)
        return nil;
    NSMutableString *out = [NSMutableString string];
    for (NSString *name in [headers.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)])
        [out appendFormat:@"%@: %@\n", name, headers[name]];
    return out;
}

static NSString *MGNetworkResponseBodyText(MGNetworkEntry *entry) {
    if (entry.responseBodySkipped)
        return [NSString stringWithFormat:MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_NOT_CAPTURED_FORMAT"),
                                          entry.MIMEType ?: @"?", MGNetworkByteString(entry.responseBytes)];
    NSData *body = [entry responseBodySnapshot];
    if (body.length == 0) {
        if (entry.state == MGNetworkEntryStatePending)
            return MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_WAITING");
        return entry.responseObserved ? MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_EMPTY") : MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_NOT_OBSERVED");
    }
    NSString *readable = MGNetworkInterceptorReadableBody(body);
    if (!readable)
        return [NSString stringWithFormat:MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_BINARY_FORMAT"), MGNetworkByteString((long long)body.length)];
    if (entry.responseBodyTruncated)
        return [NSString stringWithFormat:@"%@\n\n%@", readable,
                                          [NSString stringWithFormat:MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_TRUNCATED_FORMAT"), MGNetworkByteString((long long)body.length)]];
    return readable;
}

static NSDictionary *MGNetworkEntryExportDictionary(MGNetworkEntry *entry) {
    NSMutableDictionary *dict = [NSMutableDictionary dictionary];
    dict[@"id"] = @(entry.identifier);
    dict[@"start"] = @(entry.startDate.timeIntervalSince1970);
    dict[@"method"] = entry.method ?: @"";
    dict[@"url"] = entry.URL.absoluteString ?: @"";
    dict[@"status"] = @(entry.statusCode);
    dict[@"duration_ms"] = @(round(entry.duration * 1000.0));
    dict[@"response_bytes"] = @(entry.responseBytes);
    if (entry.graphQLName)
        dict[@"graphql_name"] = entry.graphQLName;
    if (entry.graphQLDocumentID)
        dict[@"graphql_doc_id"] = entry.graphQLDocumentID;
    if (entry.surface)
        dict[@"surface"] = entry.surface;
    if (entry.errorDescription)
        dict[@"error"] = entry.errorDescription;
    dict[@"request_headers"] = entry.requestHeaders ?: @{};
    if (entry.requestBody) {
        NSString *text = [[NSString alloc] initWithData:entry.requestBody encoding:NSUTF8StringEncoding];
        dict[@"request_body"] = text ?: [entry.requestBody base64EncodedStringWithOptions:0];
    }
    if (entry.responseHeaders)
        dict[@"response_headers"] = entry.responseHeaders;
    NSData *body = [entry responseBodySnapshot];
    if (body.length > 0) {
        NSString *text = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        if (text)
            dict[@"response_body"] = text;
    }
    return dict;
}

static NSURL *MGNetworkWriteTemporaryFile(NSString *stem, NSString *extension, NSData *data) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [NSString stringWithFormat:@"%@-%@.%@", stem, [formatter stringFromDate:[NSDate date]], extension];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    return [data writeToURL:url atomically:YES] ? url : nil;
}

// MARK: - Detail

@interface MGNetworkEntryDetailViewController : UIViewController
- (instancetype)initWithEntry:(MGNetworkEntry *)entry;
@end

@implementation MGNetworkEntryDetailViewController {
    MGNetworkEntry *_entry;
    UITextView *_textView;
    NSString *_plainText;
}

- (instancetype)initWithEntry:(MGNetworkEntry *)entry {
    self = [super init];
    if (!self)
        return nil;
    _entry = entry;
    self.title = entry.displayTitle.lastPathComponent ?: entry.displayTitle;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];

    _textView = [[UITextView alloc] initWithFrame:CGRectZero];
    _textView.translatesAutoresizingMaskIntoConstraints = NO;
    _textView.editable = NO;
    _textView.alwaysBounceVertical = YES;
    _textView.backgroundColor = [MGUtils MGColor_InstagramSecondaryBackground];
    _textView.textContainerInset = UIEdgeInsetsMake(16.0, 14.0, 16.0, 14.0);
    _textView.layer.cornerRadius = 14.0;
    [MGFont apply:[MGFont monospacedFontForStyle:MGFontStyleCaption1 weight:UIFontWeightRegular] to:_textView];
    _textView.textColor = [MGUtils MGColor_InstagramSecondaryText];
    _textView.text = MGL(@"TOOLS_NETWORK_INTERCEPTOR_LOADING");
    [self.view addSubview:_textView];

    [NSLayoutConstraint activateConstraints:@[
        [_textView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        [_textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0],
        [_textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0],
        [_textView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12.0],
    ]];

    UIBarButtonItem *shareItem = MGMediaChromeTopBarButtonItem(@"share", self, @selector(shareTapped));
    shareItem.accessibilityLabel = MGL(@"ALERT_ACTION_SHARE");
    UIBarButtonItem *copyItem = MGMediaChromeTopBarMenuButtonItem(@"copy", [self copyMenu], MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_MENU_ACCESSIBILITY"));
    MGMediaChromeSetTrailingTopBarItemGroups(self.navigationItem, @[ @[ copyItem ], @[ shareItem ] ]);

    [self reloadContent];
}

- (UIMenu *)copyMenu {
    __weak typeof(self) weakSelf = self;
    MGNetworkEntry *entry = _entry;
    UIImage *copyIcon = [MGAssetUtils menuIconNamed:@"copy"];
    UIImage *linkIcon = [MGAssetUtils menuIconNamed:@"link"];
    UIImage *textIcon = [MGAssetUtils menuIconNamed:@"text"];
    return [UIMenu menuWithChildren:@[
        [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_CURL") image:copyIcon identifier:nil handler:^(__unused UIAction *action) {
            [weakSelf copyString:[entry curlCommand]];
        }],
        [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_URL") image:linkIcon identifier:nil handler:^(__unused UIAction *action) {
            [weakSelf copyString:entry.URL.absoluteString];
        }],
        [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_RESPONSE") image:textIcon identifier:nil handler:^(__unused UIAction *action) {
            [weakSelf copyString:MGNetworkInterceptorReadableBody([entry responseBodySnapshot])];
        }],
        [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_EVERYTHING") image:copyIcon identifier:nil handler:^(__unused UIAction *action) {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf)
                [strongSelf copyString:strongSelf->_plainText];
        }],
    ]];
}

- (void)copyString:(NSString *)string {
    if (string.length == 0) {
        MGNotify(kMGNotificationNetworkInterceptor, MGL(@"ACTION_BUTTON_ACTION_BUTTON_CORE_NOTHING_COPY_TEXT"), nil, @"error_filled", MGNotificationToneError);
        return;
    }
    [UIPasteboard generalPasteboard].string = string;
    MGNotify(kMGNotificationNetworkInterceptor, MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPIED"), nil, @"circle_check_filled", MGNotificationToneSuccess);
}

- (void)shareTapped {
    NSData *data = [_plainText dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length == 0)
        return;
    NSURL *url = MGNetworkWriteTemporaryFile(@"MartyGram-Request", @"txt", data);
    [MGUtils showShareVC:url ?: _plainText];
}

- (void)reloadContent {
    MGNetworkEntry *entry = _entry;
    UIColor *headingColor = [MGUtils MGColor_InstagramPrimaryText];
    UIColor *bodyColor = [MGUtils MGColor_InstagramSecondaryText];
    // Pretty-printing a large response is not main-thread work.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableAttributedString *text = [NSMutableAttributedString new];
        NSMutableString *plain = [NSMutableString string];
        UIFont *headingFont = [MGFont monospacedFontForStyle:MGFontStyleFootnote weight:UIFontWeightBold];
        UIFont *bodyFont = [MGFont monospacedFontForStyle:MGFontStyleCaption1 weight:UIFontWeightRegular];

        void (^append)(NSString *, UIFont *, UIColor *) = ^(NSString *string, UIFont *font, UIColor *color) {
            if (string.length == 0)
                return;
            [text appendAttributedString:[[NSAttributedString alloc] initWithString:string
                                                                         attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}]];
            [plain appendString:string];
        };
        void (^section)(NSString *, NSString *) = ^(NSString *title, NSString *content) {
            append([NSString stringWithFormat:@"\n%@\n", title], headingFont, headingColor);
            append([NSString stringWithFormat:@"%@\n", content.length > 0 ? content : MGL(@"TOOLS_NETWORK_INTERCEPTOR_NONE")], bodyFont, bodyColor);
        };

        append([NSString stringWithFormat:@"%@ %@\n", entry.method, entry.URL.absoluteString ?: @"?"], headingFont, headingColor);

        NSMutableString *overview = [NSMutableString string];
        [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_STATUS"), MGNetworkStatusString(entry)];
        if (entry.state != MGNetworkEntryStatePending)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_DURATION"), MGNetworkDurationString(entry.duration)];
        [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_SIZE"), MGNetworkByteString(entry.responseBytes)];
        if (entry.MIMEType)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_CONTENT_TYPE"), entry.MIMEType];
        [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_STARTED"), MGNetworkTimeString(entry.startDate)];
        if (entry.graphQLName)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_GRAPHQL_QUERY"), entry.graphQLName];
        if (entry.graphQLDocumentID)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_DOCUMENT_ID"), entry.graphQLDocumentID];
        if (entry.surface)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_SURFACE"), entry.surface];
        if (entry.errorDescription)
            [overview appendFormat:@"%@: %@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_FIELD_ERROR"), entry.errorDescription];
        append(overview, bodyFont, bodyColor);

        section(MGL(@"TOOLS_NETWORK_INTERCEPTOR_SECTION_REQUEST_HEADERS"), MGNetworkHeaderBlock(entry.requestHeaders));

        NSMutableString *requestBody = [NSMutableString string];
        if (entry.requestBodyWasGzip)
            [requestBody appendFormat:@"%@\n", MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_DECOMPRESSED_GZIP")];
        if (entry.requestBodyNote)
            [requestBody appendFormat:@"(%@)\n", entry.requestBodyNote];
        NSString *readableRequest = MGNetworkReadableRequestBody(entry);
        if (readableRequest)
            [requestBody appendString:readableRequest];
        else if (entry.requestBody.length > 0)
            [requestBody appendFormat:MGL(@"TOOLS_NETWORK_INTERCEPTOR_BODY_BINARY_FORMAT"), MGNetworkByteString((long long)entry.requestBody.length)];
        section(MGL(@"TOOLS_NETWORK_INTERCEPTOR_SECTION_REQUEST_BODY"), requestBody);

        section(MGL(@"TOOLS_NETWORK_INTERCEPTOR_SECTION_RESPONSE_HEADERS"), MGNetworkHeaderBlock(entry.responseHeaders));
        section(MGL(@"TOOLS_NETWORK_INTERCEPTOR_SECTION_RESPONSE_BODY"), MGNetworkResponseBodyText(entry));

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_plainText = plain;
            self->_textView.attributedText = text;
        });
    });
}

@end

// MARK: - List

@interface MGNetworkInterceptorViewController () <UISearchResultsUpdating, UITableViewDataSource, UITableViewDelegate, MGChipBarDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) MGChipBar *chipBar;
@property (nonatomic, copy) NSArray<MGNetworkEntry *> *visibleEntries;
@end

@implementation MGNetworkInterceptorViewController {
    UISearchController *_searchController;
    BOOL _reloadDeferred;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (!self)
        return nil;
    self.title = MGL(@"TOOLS_NETWORK_INTERCEPTOR_TITLE");
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [MGUtils MGColor_InstagramGroupedBackground];
    // Root of its own sheet (opened from the debug button), not pushed from Settings.
    if (self.navigationController.viewControllers.firstObject == self)
        MGMediaChromeSetLeadingTopBarItems(self.navigationItem, @[ MGMediaChromeTopBarButtonItem(@"xmark", self, @selector(close)) ]);

    _searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    _searchController.obscuresBackgroundDuringPresentation = NO;
    _searchController.searchResultsUpdater = self;
    _searchController.searchBar.placeholder = MGL(@"TOOLS_NETWORK_INTERCEPTOR_SEARCH_PLACEHOLDER");
    [_searchController.searchBar setImage:[MGAssetUtils instagramIconNamed:@"search" pointSize:18.0]
                         forSearchBarIcon:UISearchBarIconSearch
                                    state:UIControlStateNormal];
    self.navigationItem.searchController = _searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    // The kind filter lives outside the search bar so it stays put whether or
    // not a search is active.
    self.chipBar = [[MGChipBar alloc] initWithFrame:CGRectZero];
    self.chipBar.translatesAutoresizingMaskIntoConstraints = NO;
    self.chipBar.delegate = self;
    self.chipBar.distributesProportionally = YES;
    [self.chipBar setItems:@[
        MGL(@"TOOLS_NETWORK_INTERCEPTOR_SCOPE_ALL"),
        MGL(@"TOOLS_NETWORK_INTERCEPTOR_SCOPE_API"),
        MGL(@"TOOLS_NETWORK_INTERCEPTOR_SCOPE_GRAPHQL"),
        MGL(@"TOOLS_NETWORK_INTERCEPTOR_SCOPE_MEDIA"),
        MGL(@"TOOLS_NETWORK_INTERCEPTOR_SCOPE_ERRORS"),
    ]
                   symbols:nil];
    self.chipBar.selectedIndex = 0;
    [self.view addSubview:self.chipBar];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.backgroundColor = [MGUtils MGColor_InstagramBackground];
    self.tableView.separatorColor = [MGUtils MGColor_InstagramSeparator];
    [self.view addSubview:self.tableView];

    [NSLayoutConstraint activateConstraints:@[
        [self.chipBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.chipBar.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [self.chipBar.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [self.chipBar.heightAnchor constraintEqualToConstant:50.0],
        [self.tableView.topAnchor constraintEqualToAnchor:self.chipBar.bottomAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(entriesChanged)
                                                 name:MGNetworkInterceptorDidChangeNotification
                                               object:nil];
    [self updateBarItems];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadEntries];
}

- (void)updateBarItems {
    BOOL recording = MGNetworkInterceptorIsRecording();
    UIBarButtonItem *recordItem = MGMediaChromeTopBarButtonItemWithTint(recording ? @"pause" : @"play_filled",
                                                                         self, @selector(toggleRecording),
                                                                         recording ? [MGUtils MGColor_InstagramDestructive] : nil,
                                                                         recording ? MGL(@"TOOLS_NETWORK_INTERCEPTOR_STOP_RECORDING") : MGL(@"TOOLS_NETWORK_INTERCEPTOR_START_RECORDING"));
    __weak typeof(self) weakSelf = self;
    UIAction *clearAction = [UIAction actionWithTitle:MGL(@"ALERT_ACTION_CLEAR")
                                                image:[MGAssetUtils menuIconNamed:@"trash"]
                                           identifier:nil
                                              handler:^(__unused UIAction *action) {
                                                  MGNetworkInterceptorClear();
                                                  [weakSelf reloadEntries];
                                              }];
    clearAction.attributes = UIMenuElementAttributesDestructive;
    UIMenu *menu = [UIMenu menuWithChildren:@[
        [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_EXPORT_JSON")
                            image:[MGAssetUtils menuIconNamed:@"share"]
                       identifier:nil
                          handler:^(__unused UIAction *action) {
                              [weakSelf exportVisible];
                          }],
        clearAction,
    ]];
    UIBarButtonItem *moreItem = MGMediaChromeTopBarMenuButtonItem(@"more", menu, MGL(@"TOOLS_NETWORK_INTERCEPTOR_MORE_ACCESSIBILITY"));
    // Two separate glass bubbles, record on the left and More on the right.
    MGMediaChromeSetTrailingTopBarItemGroups(self.navigationItem, @[ @[ recordItem ], @[ moreItem ] ]);
}

static NSString *const kMGNetworkInterceptorRevealKey = @"network_interceptor";

+ (void)present {
    if ([MGUtils revealViewControllerWithKey:kMGNetworkInterceptorRevealKey])
        return;
    [MGUtils presentViewControllerInSheet:[self new] revealKey:kMGNetworkInterceptorRevealKey];
}

- (void)close {
    [self dismissViewControllerAnimated:YES completion:nil];
}

+ (void)setRecording:(BOOL)recording clearFirst:(BOOL)clearFirst {
    if (clearFirst)
        MGNetworkInterceptorClear();
    MGNetworkInterceptorSetRecording(recording);
    MGNotify(kMGNotificationNetworkInterceptor,
              recording ? MGL(@"TOOLS_NETWORK_INTERCEPTOR_RECORDING_STARTED") : MGL(@"TOOLS_NETWORK_INTERCEPTOR_RECORDING_STOPPED"),
              nil, recording ? @"circle_check_filled" : @"info_filled",
              recording ? MGNotificationToneSuccess : MGNotificationToneInfo);
}

- (void)toggleRecording {
    [MGNetworkInterceptorViewController setRecording:!MGNetworkInterceptorIsRecording() clearFirst:NO];
    [self updateBarItems];
    [self reloadEntries];
}

- (void)exportVisible {
    NSArray<MGNetworkEntry *> *entries = self.visibleEntries ?: @[];
    if (entries.count == 0) {
        MGNotify(kMGNotificationNetworkInterceptor, MGL(@"TOOLS_NETWORK_INTERCEPTOR_EMPTY_TITLE"), nil, @"info_filled", MGNotificationToneInfo);
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:entries.count];
        for (MGNetworkEntry *entry in entries.reverseObjectEnumerator)
            [items addObject:MGNetworkEntryExportDictionary(entry)];
        NSData *data = [NSJSONSerialization dataWithJSONObject:items options:NSJSONWritingPrettyPrinted error:nil];
        NSURL *url = data ? MGNetworkWriteTemporaryFile(@"MartyGram-Network", @"json", data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (url)
                [MGUtils showShareVC:url];
        });
    });
}

// Live updates insert at the top. Reloading while the list is scrolled would
// shift the rows being read, so that waits until the list is back at the top.
- (BOOL)isAtTop {
    return self.tableView.contentOffset.y <= -self.tableView.adjustedContentInset.top + 8.0;
}

- (void)entriesChanged {
    if (!self.viewIfLoaded.window)
        return;
    if (![self isAtTop] || self.tableView.isTracking || self.tableView.isDecelerating) {
        _reloadDeferred = YES;
        return;
    }
    [self reloadEntries];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (_reloadDeferred && [self isAtTop])
        [self reloadEntries];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (!decelerate && _reloadDeferred && [self isAtTop])
        [self reloadEntries];
}

- (void)scrollViewDidScrollToTop:(UIScrollView *)scrollView {
    if (_reloadDeferred)
        [self reloadEntries];
}

- (void)reloadEntries {
    _reloadDeferred = NO;
    NSString *query = [_searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    MGNetworkScope scope = (MGNetworkScope)self.chipBar.selectedIndex;
    NSMutableArray<MGNetworkEntry *> *filtered = [NSMutableArray array];
    for (MGNetworkEntry *entry in MGNetworkInterceptorEntries()) {
        switch (scope) {
        case MGNetworkScopeAll:
            break;
        case MGNetworkScopeAPI:
            if (entry.kind != MGNetworkEntryKindAPI)
                continue;
            break;
        case MGNetworkScopeGraphQL:
            if (entry.kind != MGNetworkEntryKindGraphQL)
                continue;
            break;
        case MGNetworkScopeMedia:
            if (entry.kind != MGNetworkEntryKindMedia)
                continue;
            break;
        case MGNetworkScopeErrors:
            if (!MGNetworkEntryIsError(entry))
                continue;
            break;
        }
        if (query.length > 0) {
            NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@ %@ %@", entry.method, entry.URL.absoluteString ?: @"",
                                                            entry.graphQLName ?: @"", entry.graphQLDocumentID ?: @"", entry.surface ?: @""];
            if ([haystack rangeOfString:query options:NSCaseInsensitiveSearch].location == NSNotFound)
                continue;
        }
        [filtered addObject:entry];
    }
    self.visibleEntries = filtered;
    self.tableView.backgroundView = filtered.count == 0 ? [self emptyStateView] : nil;
    [self.tableView reloadData];
}

- (UIView *)emptyStateView {
    UIView *container = [UIView new];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[MGAssetUtils instagramIconNamed:@"empty" pointSize:96 renderingMode:UIImageRenderingModeAlwaysTemplate]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = [MGUtils MGColor_InstagramTertiaryText];
    [container addSubview:icon];

    UILabel *title = [UILabel new];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleBody weight:UIFontWeightSemibold] to:title];
    title.textColor = [MGUtils MGColor_InstagramPrimaryText];
    title.textAlignment = NSTextAlignmentCenter;
    title.numberOfLines = 0;
    title.text = MGL(@"TOOLS_NETWORK_INTERCEPTOR_EMPTY_TITLE");
    [container addSubview:title];

    UILabel *subtitle = [UILabel new];
    subtitle.translatesAutoresizingMaskIntoConstraints = NO;
    [MGFont apply:[MGFont fontForStyle:MGFontStyleSubheadline] to:subtitle];
    subtitle.textColor = [MGUtils MGColor_InstagramSecondaryText];
    subtitle.textAlignment = NSTextAlignmentCenter;
    subtitle.numberOfLines = 0;
    subtitle.text = MGNetworkInterceptorIsRecording() ? MGL(@"TOOLS_NETWORK_INTERCEPTOR_EMPTY_RECORDING_SUBTITLE")
                                                       : MGL(@"TOOLS_NETWORK_INTERCEPTOR_EMPTY_PAUSED_SUBTITLE");
    [container addSubview:subtitle];

    [NSLayoutConstraint activateConstraints:@[
        [icon.centerXAnchor constraintEqualToAnchor:container.safeAreaLayoutGuide.centerXAnchor],
        [icon.widthAnchor constraintEqualToConstant:96],
        [icon.heightAnchor constraintEqualToConstant:96],
        [title.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:18],
        // Centre the icon + text block, nudged up like the other empty screens.
        [title.centerYAnchor constraintEqualToAnchor:container.centerYAnchor constant:6],
        [title.leadingAnchor constraintEqualToAnchor:container.safeAreaLayoutGuide.leadingAnchor constant:40],
        [title.trailingAnchor constraintEqualToAnchor:container.safeAreaLayoutGuide.trailingAnchor constant:-40],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:6],
        [subtitle.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [subtitle.trailingAnchor constraintEqualToAnchor:title.trailingAnchor],
    ]];
    return container;
}

// MARK: Search

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [self reloadEntries];
}

- (void)chipBar:(MGChipBar *)bar didSelectIndex:(NSInteger)index {
    [self reloadEntries];
}

// MARK: Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.visibleEntries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const reuseIdentifier = @"MGNetworkEntryCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseIdentifier];
    if (!cell)
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:reuseIdentifier];
    cell.backgroundColor = [MGUtils MGColor_InstagramBackground];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    MGNetworkEntry *entry = self.visibleEntries[indexPath.row];
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = entry.displayTitle;
    content.textProperties.font = [MGFont fontForStyle:MGFontStyleSubheadline weight:UIFontWeightSemibold];
    content.textProperties.color = [MGUtils MGColor_InstagramPrimaryText];
    content.textProperties.numberOfLines = 2;
    content.textProperties.lineBreakMode = NSLineBreakByTruncatingMiddle;

    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObjects:entry.method, MGNetworkStatusString(entry), nil];
    if (entry.URL.host)
        [parts addObject:entry.URL.host];
    if (entry.responseBytes > 0)
        [parts addObject:MGNetworkByteString(entry.responseBytes)];
    if (entry.state != MGNetworkEntryStatePending)
        [parts addObject:MGNetworkDurationString(entry.duration)];
    [parts addObject:MGNetworkTimeString(entry.startDate)];
    content.secondaryText = [parts componentsJoinedByString:@" · "];
    content.secondaryTextProperties.font = [MGFont monospacedDigitFontForStyle:MGFontStyleCaption1 weight:UIFontWeightRegular];
    content.secondaryTextProperties.color = MGNetworkEntryIsError(entry) ? [MGUtils MGColor_InstagramDestructive]
                                                                          : [MGUtils MGColor_InstagramSecondaryText];
    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    MGNetworkEntry *entry = self.visibleEntries[indexPath.row];
    [self.navigationController pushViewController:[[MGNetworkEntryDetailViewController alloc] initWithEntry:entry] animated:YES];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
    MGNetworkEntry *entry = self.visibleEntries[indexPath.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu *(__unused NSArray<UIMenuElement *> *suggested) {
                                                        return [UIMenu menuWithChildren:@[
                                                            [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_CURL")
                                                                                image:[MGAssetUtils menuIconNamed:@"copy"]
                                                                           identifier:nil
                                                                              handler:^(__unused UIAction *action) {
                                                                                  [UIPasteboard generalPasteboard].string = [entry curlCommand];
                                                                                  MGNotify(kMGNotificationNetworkInterceptor, MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPIED"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                            [UIAction actionWithTitle:MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPY_URL")
                                                                                image:[MGAssetUtils menuIconNamed:@"link"]
                                                                           identifier:nil
                                                                              handler:^(__unused UIAction *action) {
                                                                                  [UIPasteboard generalPasteboard].string = entry.URL.absoluteString ?: @"";
                                                                                  MGNotify(kMGNotificationNetworkInterceptor, MGL(@"TOOLS_NETWORK_INTERCEPTOR_COPIED"), nil, @"circle_check_filled", MGNotificationToneSuccess);
                                                                              }],
                                                        ]];
                                                    }];
}

@end
