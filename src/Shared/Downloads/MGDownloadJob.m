#import "MGStrings.h"
#import "MGDownloadJob.h"
#import "../Account/MGAccountManager.h"

@interface MGDownloadJob ()
@property (nonatomic, strong, readwrite) MGDownloadRequest *request;
@property (nonatomic, strong, readwrite) NSMutableArray<MGDownloadItem *> *mutableItems;
@end

@implementation MGDownloadJob

- (instancetype)initWithRequest:(MGDownloadRequest *)request jobID:(NSString *)jobID {
    if (!(self = [super init]))
        return nil;
    _request = [request copy];
    _jobID = [jobID copy];
    _createdAt = request.createdAt > 0 ? request.createdAt : NSDate.date.timeIntervalSince1970;
    _updatedAt = _createdAt;
    NSMutableArray *items = [NSMutableArray array];
    [request.items enumerateObjectsUsingBlock:^(MGDownloadItemRequest *itemRequest, NSUInteger idx, BOOL *stop) {
        (void)stop;
        MGDownloadItemRequest *copy = [itemRequest copy];
        if (copy.index == 0 && idx > 0)
            copy.index = (NSInteger)idx;
        MGDownloadItem *item = [[MGDownloadItem alloc] initWithRequest:copy];
        [items addObject:item];
    }];
    _mutableItems = items;
    _title = request.titleOverride;
    // Stamp the initiating account (overridden by fromDictionary for stored jobs).
    _ownerAccountPK = [MGAccountManager currentAccountPK];
    [self recomputeDerivedState];
    return self;
}

- (NSArray<MGDownloadItem *> *)items {
    return [self.mutableItems copy];
}

- (void)markActiveItemsInterrupted {
    for (MGDownloadItem *item in self.mutableItems) {
        if (item.state == MGDownloadStateQueued || item.state == MGDownloadStateRunning || item.state == MGDownloadStateFinalizing || item.state == MGDownloadStateWaitingForPreflight) {
            item.state = MGDownloadStateInterrupted;
            item.error = MGDownloadError(MGDownloadErrorInterrupted, MGL(@"DOWNLOADS_DOWNLOAD_JOB_INTERRUPTED_INSTAGRAM_EXITED_TEXT"), MGL(@"DOWNLOADS_DOWNLOAD_JOB_RETRY_DOWNLOAD_HISTORY_TEXT"));
            item.progress = 1.0;
        }
    }
    [self recomputeDerivedState];
}

- (void)replaceItems:(NSArray<MGDownloadItem *> *)items {
    self.mutableItems = [items mutableCopy];
    [self recomputeDerivedState];
}

- (nullable MGDownloadItem *)itemWithIdentifier:(NSString *)itemID {
    for (MGDownloadItem *item in self.mutableItems) {
        if ([item.itemID isEqualToString:itemID])
            return item;
    }
    return nil;
}

- (void)recomputeDerivedState {
    NSMutableArray<NSNumber *> *states = [NSMutableArray array];
    double progressSum = 0;
    for (MGDownloadItem *item in self.mutableItems) {
        [states addObject:@(item.state)];
        progressSum += item.progress;
    }
    self.state = MGDownloadDerivedJobState(states);
    self.aggregateProgress = self.mutableItems.count > 0 ? progressSum / (double)self.mutableItems.count : 0;
    switch (self.request.destination) {
    case MGDownloadDestinationPhotos:
        self.completionAction = @"openPhotos";
        break;
    case MGDownloadDestinationGallery:
        self.completionAction = @"openGallery";
        break;
    default:
        self.completionAction = nil;
        break;
    }
}

- (id)copyWithZone:(NSZone *)zone {
    MGDownloadJob *c = [[[self class] allocWithZone:zone] initWithRequest:self.request jobID:self.jobID];
    c.updatedAt = _updatedAt;
    c.state = _state;
    c.aggregateProgress = _aggregateProgress;
    c.title = [_title copy];
    c.detail = [_detail copy];
    c.completionAction = [_completionAction copy];
    c.ownerAccountPK = [_ownerAccountPK copy]; // preserve owner (init re-stamped it)
    NSMutableArray *items = [NSMutableArray array];
    for (MGDownloadItem *item in self.items) {
        [items addObject:[item copy]];
    }
    [c replaceItems:items];
    return c;
}

- (NSDictionary *)dictionaryRepresentation {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"jobID"] = self.jobID ?: @"";
    d[@"createdAt"] = @(self.createdAt);
    d[@"updatedAt"] = @(self.updatedAt);
    d[@"state"] = @(self.state);
    d[@"aggregateProgress"] = @(self.aggregateProgress);
    if (self.completionAction)
        d[@"completionAction"] = self.completionAction;
    if (self.ownerAccountPK)
        d[@"ownerAccountPK"] = self.ownerAccountPK;
    d[@"request"] = [self.request dictionaryRepresentation];
    NSMutableArray *items = [NSMutableArray array];
    for (MGDownloadItem *item in self.items) {
        [items addObject:[item dictionaryRepresentation]];
    }
    d[@"items"] = items;
    return d;
}

+ (instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:NSDictionary.class])
        return nil;
    MGDownloadRequest *request = [MGDownloadRequest fromDictionary:dict[@"request"]];
    if (!request)
        return nil;
    NSString *jobID = dict[@"jobID"] ?: NSUUID.UUID.UUIDString;
    MGDownloadJob *job = [[self alloc] initWithRequest:request jobID:jobID];
    job.updatedAt = [dict[@"updatedAt"] doubleValue];
    job.completionAction = dict[@"completionAction"];
    job.ownerAccountPK = dict[@"ownerAccountPK"]; // nil for legacy/pre-feature jobs (overrides init stamp)
    NSMutableArray *items = [NSMutableArray array];
    NSArray *storedItems = dict[@"items"] ?: @[];
    [storedItems enumerateObjectsUsingBlock:^(NSDictionary *entry, NSUInteger idx, BOOL *stop) {
        (void)stop;
        MGDownloadItemRequest *itemRequest = idx < request.items.count ? request.items[idx] : nil;
        MGDownloadItem *item = [MGDownloadItem fromDictionary:entry request:itemRequest];
        if (item)
            [items addObject:item];
    }];
    if (items.count > 0)
        [job replaceItems:items];
    [job recomputeDerivedState];
    return job;
}

@end
