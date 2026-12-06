//  MGLanguagePackCatalog.m

#import "MGLanguagePackCatalog.h"
#import "MGLanguagePack.h"
#import "MGStrings.h"
#import "../../Utils.h"

NSString *const MGLanguageCatalogDefaultURL = @"https://raw.githubusercontent.com/efibalogh/martygram-ig/main/catalog.json";
NSString *const MGLanguageCatalogErrorDomain = @"MGLanguageCatalogErrorDomain";

static NSString *const kMGCatalogURLPref = @"langpack_catalog_url";
static const NSUInteger kMGMaxCatalogBytes = 512 * 1024;  // an index of ~50 langs is a few KB
// A hard deadline on the whole fetch. The session's own timeouts only start once it has a host to
// connect to, and the DNS lookup ahead of it can sit for the better part of a minute with no network
// before it gives up, which leaves a screen saying "Loading languages" long past the point anyone
// would call it loading. Whatever happens, the caller hears back within this.
static const NSTimeInterval kMGCatalogDeadline = 20.0;

@implementation MGLanguageCatalogEntry
- (NSString *)displayName {
    if (self.endonym.length) return self.endonym;
    if (self.name.length) return self.name;
    return self.code ?: @"";
}
@end

#pragma mark - Bounded JSON fetcher

@interface MGCatalogFetcher : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableData *buffer;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) void (^completion)(NSData *_Nullable, NSError *_Nullable);
@property (atomic, assign) BOOL finished;
@end

static NSMutableSet<MGCatalogFetcher *> *sMGActiveFetchers;

@implementation MGCatalogFetcher

- (void)finishWithData:(NSData *)data error:(NSError *)error {
    @synchronized(self) { if (self.finished) return; self.finished = YES; }
    void (^completion)(NSData *, NSError *) = self.completion;
    if (completion) completion(data, error);
    [self.session finishTasksAndInvalidate];
    @synchronized([MGCatalogFetcher class]) { [sMGActiveFetchers removeObject:self]; }
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    if (self.finished) return;
    if (!self.buffer) self.buffer = [NSMutableData data];
    if (self.buffer.length + data.length > kMGMaxCatalogBytes) {
        [dataTask cancel];
        [self finishWithData:nil error:[NSError errorWithDomain:MGLanguageCatalogErrorDomain code:2 userInfo:nil]];
        return;
    }
    [self.buffer appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (self.finished) return;
    if (error) { [self finishWithData:nil error:error]; return; }
    NSHTTPURLResponse *http = [task.response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)task.response : nil;
    if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
        [self finishWithData:nil error:[NSError errorWithDomain:MGLanguageCatalogErrorDomain code:3 userInfo:nil]];
        return;
    }
    [self finishWithData:self.buffer error:nil];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *_Nullable))completionHandler {
    // A hop only has to stay on https without userinfo.
    NSURL *next = request.URL;
    if ([next.scheme.lowercaseString isEqualToString:@"https"] && next.host.length && !next.user.length && !next.password.length) {
        completionHandler(request);
    } else {
        completionHandler(nil);
        [self finishWithData:nil error:[NSError errorWithDomain:MGLanguageCatalogErrorDomain code:4 userInfo:nil]];
    }
}

@end

#pragma mark -

@implementation MGLanguagePackCatalog

+ (NSURL *)catalogURL {
    NSString *override = [MGUtils getStringPref:kMGCatalogURLPref];
    NSURL *url = override.length ? [NSURL URLWithString:override] : nil;
    if (url && [url.scheme.lowercaseString isEqualToString:@"https"] && url.host.length) return url;
    return [NSURL URLWithString:MGLanguageCatalogDefaultURL];
}

+ (NSError *)catalogError { return [NSError errorWithDomain:MGLanguageCatalogErrorDomain code:1
                                                  userInfo:@{ NSLocalizedDescriptionKey: MGL(@"LANGUAGE_PACK_CATALOG_ERROR") }]; }

+ (nullable MGLanguageCatalogEntry *)entryFromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *code = dict[@"code"];
    NSString *urlString = dict[@"url"];
    if (![code isKindOfClass:[NSString class]] || !MGLanguageCodeIsWellFormed(code)) return nil;
    if (![urlString isKindOfClass:[NSString class]]) return nil;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"] || url.host.length == 0) return nil;
    MGLanguageCatalogEntry *entry = [MGLanguageCatalogEntry new];
    entry.code = code;  // preserved verbatim (last-resort displayName fallback + install code)
    entry.name = [dict[@"name"] isKindOfClass:[NSString class]] ? dict[@"name"] : code;
    entry.endonym = [dict[@"endonym"] isKindOfClass:[NSString class]] ? dict[@"endonym"] : nil;
    entry.url = url;
    entry.sha256 = [dict[@"sha256"] isKindOfClass:[NSString class]] ? [dict[@"sha256"] lowercaseString] : nil;
    entry.bytes = [dict[@"bytes"] isKindOfClass:[NSNumber class]] ? [dict[@"bytes"] longLongValue] : 0;
    NSInteger coverage = [dict[@"coverage"] isKindOfClass:[NSNumber class]] ? [dict[@"coverage"] integerValue] : 0;
    entry.coverage = MIN(100, MAX(0, coverage));
    return entry;
}

+ (NSArray<MGLanguageCatalogEntry *> *)parseEntries:(NSData *)data {
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *packs = [root isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)root)[@"packs"] : nil;
    if (![packs isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray<MGLanguageCatalogEntry *> *entries = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (id item in packs) {
        MGLanguageCatalogEntry *entry = [self entryFromDictionary:item];
        NSString *key = entry.code.lowercaseString;  // case-insensitive dedup
        if (entry && key.length && ![seen containsObject:key]) { [seen addObject:key]; [entries addObject:entry]; }
    }
    // A feed that listed packs but where EVERY row failed validation (e.g. a server-side schema change)
    // is a broken catalog, not an empty one — return nil so the UI shows an error, not "no new languages".
    if (packs.count > 0 && entries.count == 0) return nil;
    [entries sortUsingComparator:^NSComparisonResult(MGLanguageCatalogEntry *a, MGLanguageCatalogEntry *b) {
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];
    return [entries copy];
}

+ (void)fetchEntriesWithCompletion:(void (^)(NSArray<MGLanguageCatalogEntry *> *_Nullable, NSError *_Nullable))completion {
    NSParameterAssert(completion);
    // One-shot: the deadline below races the real result, and whichever arrives first is the answer.
    __block BOOL delivered = NO;
    NSObject *deliveryLock = [NSObject new];
    void (^done)(NSArray *, NSError *) = ^(NSArray *entries, NSError *error) {
        @synchronized(deliveryLock) {
            if (delivered) return;
            delivered = YES;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(entries, error); });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGCatalogDeadline * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (!delivered)
            MGLog(@"i18n", @"[LangPackCatalog] giving up after %.0fs", kMGCatalogDeadline);
        done(nil, [self catalogError]);  // no-op if the fetch already answered
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSURL *catalogURL = [self catalogURL];
        MGCatalogFetcher *fetcher = [MGCatalogFetcher new];
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 12.0;
        cfg.timeoutIntervalForResource = 20.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        fetcher.session = [NSURLSession sessionWithConfiguration:cfg delegate:fetcher delegateQueue:nil];
        fetcher.completion = ^(NSData *data, NSError *error) {
            if (error || data.length == 0) { done(nil, [self catalogError]); return; }
            NSArray *entries = [self parseEntries:data];
            if (!entries) { done(nil, [self catalogError]); return; }
            MGLog(@"i18n", @"[LangPackCatalog] fetched %lu entries", (unsigned long)entries.count);
            done(entries, nil);
        };
        @synchronized([MGCatalogFetcher class]) {
            if (!sMGActiveFetchers) sMGActiveFetchers = [NSMutableSet set];
            [sMGActiveFetchers addObject:fetcher];
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:catalogURL];
        [request setValue:@"MartyGram-LanguagePack/1.0" forHTTPHeaderField:@"User-Agent"];
        [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
        [[fetcher.session dataTaskWithRequest:request] resume];
    });
}

@end
