#import "MGStrings.h"
#import "MGDeletedMessagesCapture.h"
#import "../../../Shared/MediaDownload/MGDashParser.h"
#import "../../../Shared/MediaDownload/MGMediaFFmpeg.h"
#import "../../../Shared/ActionButton/ActionButtonLookupUtils.h"
#import "../../../Shared/MediaPreview/MGImageFormat.h"
#import "../../../Shared/Messages/MGDirectSeenContext.h"
#import "../../../Shared/Messages/MGDirectUserResolver.h"
#import "../../../Shared/Privacy/MGProtectedAccounts.h"
#import "../../../Utils.h"
#import "MGDeletedMessagesModels.h"
#import "MGDeletedMessagesStorage.h"
#import <objc/runtime.h>

#pragma mark - Lazy weak-ref cache

// Stash a weak ref at insert; on unsend, promote to strong and snapshot.
// Aged-out messages fall back to a `_messagesByServerId` read.

static NSMapTable *mgMessageRefs(void) {
    static NSMapTable *t;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        t = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPersonality
                                  valueOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPersonality];
    });
    return t;
}

static NSObject *mgMessageRefsLock(void) {
    static NSObject *o;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        o = [NSObject new];
    });
    return o;
}

static dispatch_queue_t mgCaptureQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.martygram.deletedmessages.capture", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

static dispatch_queue_t mgDownloadQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.martygram.deletedmessages.download", DISPATCH_QUEUE_CONCURRENT);
    });
    return q;
}

static NSURLSession *mgSharedSession(void) {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 30;
        cfg.timeoutIntervalForResource = 120;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        s = [NSURLSession sessionWithConfiguration:cfg];
    });
    return s;
}

static BOOL mgCaptureEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_deleted_log"];
}

static MGDashRepresentation *mgBestDashRepresentation(NSArray<MGDashRepresentation *> *reps, BOOL video) {
    MGDashRepresentation *best = nil;
    for (MGDashRepresentation *rep in reps) {
        NSString *type = rep.contentType.lowercaseString ?: @"";
        BOOL isVideo = [type containsString:@"video"] || rep.width > 0 || rep.height > 0;
        BOOL isAudio = [type containsString:@"audio"] || (!isVideo && rep.url != nil);
        if (video ? !isVideo : !isAudio)
            continue;
        if (!best) {
            best = rep;
            continue;
        }
        NSInteger area = rep.width * rep.height;
        NSInteger bestArea = best.width * best.height;
        if (video) {
            if (area > bestArea || (area == bestArea && rep.bandwidth > best.bandwidth))
                best = rep;
        } else if (rep.bandwidth > best.bandwidth) {
            best = rep;
        }
    }
    return best;
}

#pragma mark - Ivar / selector helpers

static NSString *mgStrIvar(id obj, const char *name) {
    if (!obj || !name)
        return nil;
    Ivar iv = NULL;
    for (Class c = [obj class]; c && !iv; c = class_getSuperclass(c))
        iv = class_getInstanceVariable(c, name);
    if (!iv)
        return nil;
    @try {
        id v = object_getIvar(obj, iv);
        return [v isKindOfClass:[NSString class]] ? v : nil;
    } @catch (__unused id e) {
        return nil;
    }
}

static id mgAnyIvar(id obj, const char *name) {
    if (!obj || !name)
        return nil;
    Ivar iv = NULL;
    for (Class c = [obj class]; c && !iv; c = class_getSuperclass(c))
        iv = class_getInstanceVariable(c, name);
    if (!iv)
        return nil;
    @try {
        return object_getIvar(obj, iv);
    } @catch (__unused id e) {
        return nil;
    }
}

static double mgDoubleSelector(id obj, NSString *selName) {
    if (!obj)
        return 0;
    SEL sel = NSSelectorFromString(selName);
    if (![obj respondsToSelector:sel])
        return 0;
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        const char *rt = sig.methodReturnType;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = obj;
        inv.selector = sel;
        [inv invoke];
        if (strcmp(rt, "d") == 0) {
            double r;
            [inv getReturnValue:&r];
            return r;
        }
        if (strcmp(rt, "f") == 0) {
            float r;
            [inv getReturnValue:&r];
            return (double)r;
        }
        if (strcmp(rt, "q") == 0) {
            long long r;
            [inv getReturnValue:&r];
            return (double)r;
        }
        if (strcmp(rt, "i") == 0) {
            int r;
            [inv getReturnValue:&r];
            return (double)r;
        }
    } @catch (__unused id e) {
    }
    return 0;
}

// Filter out NSObject's `<ClassName: 0xaddr>` description fallback.
static BOOL mgIsDescriptionFallback(NSString *s) {
    if (!s.length)
        return NO;
    return [s hasPrefix:@"<"] && [s containsString:@": 0x"] && [s hasSuffix:@">"];
}

static NSString *mgTryStringSelectors(id obj, NSArray<NSString *> *names) {
    if (!obj)
        return nil;
    for (NSString *n in names) {
        SEL s = NSSelectorFromString(n);
        if (![obj respondsToSelector:s])
            continue;
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)(obj, s);
            NSString *str = nil;
            if ([v isKindOfClass:[NSString class]])
                str = v;
            else if ([v isKindOfClass:[NSAttributedString class]])
                str = [(NSAttributedString *)v string];
            if (!str.length || mgIsDescriptionFallback(str))
                continue;
            return str;
        } @catch (__unused id e) {
        }
    }
    return nil;
}

static NSString *mgTryURLSelectors(id obj, NSArray<NSString *> *names) {
    if (!obj)
        return nil;
    for (NSString *n in names) {
        SEL s = NSSelectorFromString(n);
        if (![obj respondsToSelector:s])
            continue;
        @try {
            id v = ((id (*)(id, SEL))objc_msgSend)(obj, s);
            if ([v isKindOfClass:[NSURL class]]) {
                NSString *str = [(NSURL *)v absoluteString];
                if (str.length)
                    return str;
            }
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                return v;
        } @catch (__unused id e) {
        }
    }
    return nil;
}

static id mgTryObjectSelector(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    if (!obj || ![obj respondsToSelector:sel])
        return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    }
    @catch (__unused id e) {
        return nil;
    }
}

static BOOL mgBoolSelector(id obj, NSString *name, BOOL *found) {
    if (found)
        *found = NO;
    SEL sel = NSSelectorFromString(name);
    if (!obj || ![obj respondsToSelector:sel])
        return NO;
    @try {
        NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
        if (!sig)
            return NO;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = obj;
        inv.selector = sel;
        [inv invoke];
        BOOL value = NO;
        [inv getReturnValue:&value];
        if (found)
            *found = YES;
        return value;
    } @catch (__unused id e) {
        return NO;
    }
}

static BOOL mgBoolIvar(id obj, const char *name, BOOL *found) {
    if (found)
        *found = NO;
    if (!obj || !name)
        return NO;
    Ivar iv = NULL;
    for (Class c = [obj class]; c && !iv; c = class_getSuperclass(c))
        iv = class_getInstanceVariable(c, name);
    if (!iv)
        return NO;
    const char *type = ivar_getTypeEncoding(iv);
    if (!type || (type[0] != 'B' && type[0] != 'c'))
        return NO;
    @try {
        BOOL value = *(BOOL *)((uint8_t *)(__bridge void *)obj + ivar_getOffset(iv));
        if (found)
            *found = YES;
        return value;
    } @catch (__unused id e) {
        return NO;
    }
}

static BOOL mgSemanticIsSticker(id obj, BOOL *found) {
    BOOL value = mgBoolSelector(obj, @"isSticker", found);
    if (found && *found)
        return value;
    return mgBoolIvar(obj, "_isSticker", found);
}

static NSString *mgURLStringValue(id value) {
    if ([value isKindOfClass:[NSURL class]])
        return [(NSURL *)value absoluteString];
    if ([value isKindOfClass:[NSString class]])
        return [(NSString *)value length] ? value : nil;
    return nil;
}

static id mgFindObjectWithClassNamesRecursive(id obj, NSSet<NSString *> *classNames, int depth,
                                               NSMutableSet<NSValue *> *visited) {
    if (!obj || depth < 0)
        return nil;
    if ([classNames containsObject:NSStringFromClass([obj class])])
        return obj;
    if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]] || [obj isKindOfClass:[NSDate class]] || [obj isKindOfClass:[NSURL class]])
        return nil;
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id value in (NSArray *)obj) {
            id found = mgFindObjectWithClassNamesRecursive(value, classNames, depth - 1, visited);
            if (found)
                return found;
        }
        return nil;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        for (id value in [(NSDictionary *)obj allValues]) {
            id found = mgFindObjectWithClassNamesRecursive(value, classNames, depth - 1, visited);
            if (found)
                return found;
        }
        return nil;
    }
    NSValue *box = [NSValue valueWithNonretainedObject:obj];
    if ([visited containsObject:box])
        return nil;
    [visited addObject:box];
    for (Class c = [obj class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *type = ivar_getTypeEncoding(ivars[i]);
            if (!type || type[0] != '@')
                continue;
            id value = nil;
            @try {
                value = object_getIvar(obj, ivars[i]);
            } @catch (__unused id e) {
            }
            id found = mgFindObjectWithClassNamesRecursive(value, classNames, depth - 1, visited);
            if (found) {
                free(ivars);
                return found;
            }
        }
        if (ivars)
            free(ivars);
    }
    return nil;
}

static id mgFindObjectWithClassNames(id obj, NSArray<NSString *> *classNames, int depth) {
    return mgFindObjectWithClassNamesRecursive(obj, [NSSet setWithArray:classNames], depth, [NSMutableSet set]);
}

static NSString *mgGiphyMediaURL(id giphy) {
    id imageModels = mgTryObjectSelector(giphy, @"imageModels");
    if (![imageModels isKindOfClass:[NSDictionary class]])
        return nil;
    for (NSString *configName in @[ @"webpConfig", @"gifConfig", @"mp4Config" ]) {
        for (id imageModel in [(NSDictionary *)imageModels allValues]) {
            id config = mgTryObjectSelector(imageModel, configName);
            NSString *url = mgURLStringValue(mgTryObjectSelector(config, @"url"));
            if (url.length)
                return url;
        }
    }
    return nil;
}

static NSString *mgStickerMediaURL(id sticker) {
    id store = mgAnyIvar(sticker, "_storeSticker");
    id facebook = mgAnyIvar(sticker, "_fbSticker");
    for (NSString *selector in @[ @"animatedPreviewImageURL", @"imageURL", @"fallbackImageURL",
                                  @"staticPreviewImageURL", @"url" ]) {
        NSString *url = mgURLStringValue(mgTryObjectSelector(store ?: facebook, selector));
        if (url.length)
            return url;
    }
    return nil;
}

static NSDate *mgDateFromSnapshotValue(id value) {
    if ([value isKindOfClass:[NSDate class]])
        return value;
    if ([value isKindOfClass:[NSNumber class]])
        return [NSDate dateWithTimeIntervalSince1970:[value doubleValue]];
    return nil;
}

static NSDictionary *mgJSONSafeSnapshot(NSDictionary *snapshot) {
    NSMutableDictionary *safe = [NSMutableDictionary dictionaryWithCapacity:snapshot.count];
    for (NSString *key in snapshot) {
        id value = snapshot[key];
        if ([value isKindOfClass:[NSDate class]])
            value = @([(NSDate *)value timeIntervalSince1970]);
        if (value)
            safe[key] = value;
    }
    NSString *sid = safe[@"sid"];
    if (sid.length)
        safe[@"message_id"] = sid;
    return safe;
}

#pragma mark - URL scanner (recursive, scored)

static void mgScanForURLsRecursive(id obj, int depth,
                                    NSString **outMedia, int *mediaScore,
                                    NSString **outThumb, int *thumbScore,
                                    NSString *parentName) {
    if (!obj || depth < 0)
        return;
    if ([obj isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)obj;
        BOOL urlShaped = NO;
        for (NSString *p in @[ @"http://", @"https://", @"instagram://",
                               @"fb://", @"fbthreads://", @"intent://" ]) {
            if ([s hasPrefix:p]) {
                urlShaped = YES;
                break;
            }
        }
        if (!urlShaped)
            return;

        NSString *n = parentName ?: @"";
        BOOL thumbHint = [n containsString:@"thumb"] || [n containsString:@"preview"] || [n containsString:@"poster"] || [n containsString:@"cover"];
        BOOL mediaHint = [n containsString:@"playable"] || [n containsString:@"video"] || [n containsString:@"audio"] || [n containsString:@"voice"] || [n containsString:@"asset"] || [n containsString:@"download"] || [n containsString:@"src"] || [n containsString:@"url"];
        BOOL imageHint = [n containsString:@"image"] || [n containsString:@"photo"];

        int score = 1;
        if (mediaHint)
            score = 4;
        if (imageHint)
            score = thumbHint ? 2 : 3;
        if (thumbHint) {
            if (score > *thumbScore) {
                *thumbScore = score;
                *outThumb = s;
            }
        } else {
            if (score > *mediaScore) {
                *mediaScore = score;
                *outMedia = s;
            }
        }
        return;
    }
    if ([obj isKindOfClass:[NSURL class]]) {
        NSString *s = [(NSURL *)obj absoluteString];
        if (s.length)
            mgScanForURLsRecursive(s, depth, outMedia, mediaScore, outThumb, thumbScore, parentName);
        return;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)obj)
            mgScanForURLsRecursive(e, depth - 1, outMedia, mediaScore, outThumb, thumbScore, parentName);
        return;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = obj;
        for (id k in d) {
            id v = d[k];
            NSString *kn = [k isKindOfClass:[NSString class]] ? (NSString *)k : parentName;
            mgScanForURLsRecursive(v, depth - 1, outMedia, mediaScore, outThumb, thumbScore, kn);
        }
        return;
    }
    Class cls = [obj class];
    NSString *cn = NSStringFromClass(cls);
    if ([cn hasPrefix:@"NS"] || [cn hasPrefix:@"_NS"] || [cn hasPrefix:@"OS"] || [cn hasPrefix:@"__"])
        return;
    for (Class c = cls; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int n = 0;
        Ivar *list = class_copyIvarList(c, &n);
        for (unsigned int i = 0; i < n; i++) {
            const char *type = ivar_getTypeEncoding(list[i]);
            if (!type || type[0] != '@')
                continue;
            const char *name = ivar_getName(list[i]);
            id v = nil;
            @try {
                v = object_getIvar(obj, list[i]);
            } @catch (__unused id e) {
            }
            if (!v)
                continue;
            NSString *nameStr = name ? @(name) : parentName;
            mgScanForURLsRecursive(v, depth - 1, outMedia, mediaScore, outThumb, thumbScore, nameStr);
        }
        if (list)
            free(list);
    }
}

#pragma mark - Token-based kind classifier

static void mgCollectIvarNames(id obj, int depth, NSMutableSet *visited, NSMutableSet<NSString *> *out) {
    if (!obj || depth < 0)
        return;
    if ([obj isKindOfClass:[NSArray class]]) {
        for (id e in (NSArray *)obj)
            mgCollectIvarNames(e, depth - 1, visited, out);
        return;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = obj;
        for (id k in d) {
            if ([k isKindOfClass:[NSString class]])
                [out addObject:[(NSString *)k lowercaseString]];
            mgCollectIvarNames(d[k], depth - 1, visited, out);
        }
        return;
    }
    if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]] || [obj isKindOfClass:[NSDate class]] || [obj isKindOfClass:[NSURL class]])
        return;
    NSValue *box = [NSValue valueWithNonretainedObject:obj];
    if ([visited containsObject:box])
        return;
    [visited addObject:box];
    Class cls = [obj class];
    NSString *cn = NSStringFromClass(cls);
    if ([cn hasPrefix:@"NS"] || [cn hasPrefix:@"_NS"] || [cn hasPrefix:@"OS"] || [cn hasPrefix:@"__"])
        return;
    [out addObject:cn.lowercaseString];
    // Only object-typed ivars holding values — IG declares every variant slot up-front, most nil.
    for (Class c = cls; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int n = 0;
        Ivar *list = class_copyIvarList(c, &n);
        for (unsigned int i = 0; i < n; i++) {
            const char *name = ivar_getName(list[i]);
            const char *type = ivar_getTypeEncoding(list[i]);
            if (!type || type[0] != '@')
                continue;
            id v = nil;
            @try {
                v = object_getIvar(obj, list[i]);
            } @catch (__unused id e) {
            }
            if (!v)
                continue;
            if (name)
                [out addObject:[@(name) lowercaseString]];
            mgCollectIvarNames(v, depth - 1, visited, out);
        }
        if (list)
            free(list);
    }
}

static BOOL mgSetContainsAny(NSSet<NSString *> *set, NSArray<NSString *> *needles) {
    for (NSString *n in needles) {
        for (NSString *tok in set)
            if ([tok containsString:n])
                return YES;
    }
    return NO;
}

#pragma mark - Sender / metadata extraction

static NSString *mgSidFromMessage(id m) {
    id meta = mgAnyIvar(m, "_metadata");
    if (!meta)
        return nil;
    NSString *sid = mgStrIvar(meta, "_serverId") ?: mgStrIvar(meta, "_messageServerId");
    if (!sid.length) {
        id key = mgAnyIvar(meta, "_key");
        if (key)
            sid = mgStrIvar(key, "_serverId") ?: mgStrIvar(key, "_messageServerId");
    }
    return sid;
}

static NSString *mgSenderPkFromMessage(id m) {
    id meta = mgAnyIvar(m, "_metadata");
    return mgStrIvar(meta, "_senderPk");
}

static NSDate *mgSentAtFromMessage(id m) {
    id meta = mgAnyIvar(m, "_metadata");
    if (!meta)
        return nil;
    static const char *names[] = {"_serverTimestamp", "_clientTimestamp", "_timestamp"};
    for (int i = 0; i < 3; i++) {
        id v = mgAnyIvar(meta, names[i]);
        if ([v isKindOfClass:[NSDate class]])
            return v;
        if ([v isKindOfClass:[NSNumber class]]) {
            double d = [(NSNumber *)v doubleValue];
            if (d > 1.0e12)
                d /= 1.0e9;
            else if (d > 1.0e10)
                d /= 1.0e3;
            if (d > 0)
                return [NSDate dateWithTimeIntervalSince1970:d];
        }
    }
    return nil;
}

// fieldCache (snake_case Pando dict) — KVC returns NSNull for many IGUser fields.
static void mgResolveSenderInfo(NSString *pk, NSString **outUser, NSString **outName, NSString **outPic) {
    if (!pk.length)
        return;
    NSString *u = mgDirectUserResolverUsernameForPK(pk);
    NSString *p = mgDirectUserResolverProfilePicURLStringForPK(pk);
    NSString *fn = nil;
    id user = mgDirectUserResolverUserForPK(pk);
    if (user) {
        Ivar fcIv = NULL;
        for (Class c = [user class]; c && !fcIv; c = class_getSuperclass(c))
            fcIv = class_getInstanceVariable(c, "_fieldCache");
        NSDictionary *fc = nil;
        if (fcIv) {
            id raw = object_getIvar(user, fcIv);
            if ([raw isKindOfClass:[NSDictionary class]])
                fc = raw;
        }
        id (^fcStr)(NSString *) = ^id(NSString *k) {
            id v = fc[k];
            return [v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0 ? v : nil;
        };
        if (!u.length)
            u = fcStr(@"username");
        if (!p.length)
            p = fcStr(@"profile_pic_url");
        fn = fcStr(@"full_name");
        if (!fn.length) {
            @try {
                id kvc = [user valueForKey:@"fullName"];
                if ([kvc isKindOfClass:[NSString class]])
                    fn = kvc;
            } @catch (__unused id e) {
            }
        }
    }
    if (outUser)
        *outUser = u;
    if (outName)
        *outName = fn;
    if (outPic)
        *outPic = p;
}

#pragma mark - Share/link title fallback

// Walks string ivars by name (title/caption/headline/...). First non-empty wins; longer wins ties.
static NSString *mgExtractShareTitle(id obj) {
    if (!obj)
        return nil;
    NSMutableSet *visited = [NSMutableSet set];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:obj];
    NSString *best = nil;
    NSArray<NSString *> *keys = @[ @"title", @"caption", @"text", @"name",
                                   @"description", @"summary", @"label",
                                   @"username", @"headline" ];
    int hops = 0;
    while (stack.count && hops++ < 64) {
        id cur = stack.lastObject;
        [stack removeLastObject];
        if (!cur)
            continue;
        if ([cur isKindOfClass:[NSArray class]]) {
            for (id e in (NSArray *)cur)
                [stack addObject:e];
            continue;
        }
        if ([cur isKindOfClass:[NSString class]] || [cur isKindOfClass:[NSNumber class]] || [cur isKindOfClass:[NSDate class]] || [cur isKindOfClass:[NSURL class]])
            continue;
        NSValue *box = [NSValue valueWithNonretainedObject:cur];
        if ([visited containsObject:box])
            continue;
        [visited addObject:box];
        NSString *cn = NSStringFromClass([cur class]);
        if ([cn hasPrefix:@"NS"] || [cn hasPrefix:@"_NS"] || [cn hasPrefix:@"OS"] || [cn hasPrefix:@"__"])
            continue;
        for (Class c = [cur class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            unsigned int n = 0;
            Ivar *list = class_copyIvarList(c, &n);
            for (unsigned int i = 0; i < n; i++) {
                const char *type = ivar_getTypeEncoding(list[i]);
                if (!type || type[0] != '@')
                    continue;
                const char *name = ivar_getName(list[i]);
                id v = nil;
                @try {
                    v = object_getIvar(cur, list[i]);
                } @catch (__unused id e) {
                }
                if (!v)
                    continue;
                NSString *nameStr = name ? [@(name) lowercaseString] : @"";
                if ([v isKindOfClass:[NSString class]]) {
                    for (NSString *needle in keys) {
                        if (![nameStr containsString:needle])
                            continue;
                        NSString *s = v;
                        if (s.length && (!best || s.length > best.length))
                            best = s;
                    }
                } else {
                    [stack addObject:v];
                }
            }
            if (list)
                free(list);
        }
    }
    return best;
}

#pragma mark - Voice metadata sniffer

static void mgScanVoiceMetadata(id media, double *outDuration, NSArray **outWaveform) {
    NSMutableSet *visited = [NSMutableSet set];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:media];
    while (stack.count) {
        id cur = stack.lastObject;
        [stack removeLastObject];
        if (!cur)
            continue;
        if ([cur isKindOfClass:[NSArray class]]) {
            for (id e in cur)
                [stack addObject:e];
            continue;
        }
        if ([cur isKindOfClass:[NSString class]] || [cur isKindOfClass:[NSNumber class]] || [cur isKindOfClass:[NSDate class]] || [cur isKindOfClass:[NSURL class]])
            continue;
        NSValue *box = [NSValue valueWithNonretainedObject:cur];
        if ([visited containsObject:box])
            continue;
        [visited addObject:box];
        NSString *cn = NSStringFromClass([cur class]);
        if ([cn hasPrefix:@"NS"] || [cn hasPrefix:@"_NS"] || [cn hasPrefix:@"OS"] || [cn hasPrefix:@"__"])
            continue;

        if (!*outDuration) {
            double cand = mgDoubleSelector(cur, @"durationInSeconds");
            if (cand <= 0)
                cand = mgDoubleSelector(cur, @"duration");
            if (cand <= 0) {
                for (Class c = [cur class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
                    Ivar iv = class_getInstanceVariable(c, "_durationMs");
                    if (!iv)
                        iv = class_getInstanceVariable(c, "_instamadillo_durationMs");
                    if (!iv)
                        continue;
                    const char *t = ivar_getTypeEncoding(iv);
                    ptrdiff_t off = ivar_getOffset(iv);
                    if (t[0] == 'Q' || t[0] == 'q') {
                        long long ms = *(long long *)((char *)(__bridge void *)cur + off);
                        if (ms > 0)
                            cand = (double)ms / 1000.0;
                    }
                    break;
                }
            }
            if (cand > 0)
                *outDuration = cand;
        }
        if (!*outWaveform) {
            id cand = mgAnyIvar(cur, "_averageVolume")
                          ?: mgAnyIvar(cur, "_waveformData")
                             ?
                         : mgAnyIvar(cur, "_waveform")
                             ?
                             : mgAnyIvar(cur, "_amplitudes");
            if ([cand isKindOfClass:[NSArray class]])
                *outWaveform = cand;
        }
        for (Class c = [cur class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            unsigned int n = 0;
            Ivar *list = class_copyIvarList(c, &n);
            for (unsigned int i = 0; i < n; i++) {
                const char *type = ivar_getTypeEncoding(list[i]);
                if (!type || type[0] != '@')
                    continue;
                id v = nil;
                @try {
                    v = object_getIvar(cur, list[i]);
                } @catch (__unused id e) {
                }
                if (v)
                    [stack addObject:v];
            }
            if (list)
                free(list);
        }
    }
}

#pragma mark - Share subtype / preview helpers

// Classify what a shared post actually is from its deep-link / target URL and
// (as a hint) the XMA content type. Returns "reel"/"post"/"story"/"profile"/
// "note"/"location"/"audio", or nil when it's an ordinary link or unknowable.
static NSString *mgShareSubtypeFromTarget(NSString *urlStr, NSString *contentType) {
    NSString *ct = [contentType isKindOfClass:[NSString class]] ? contentType.lowercaseString : @"";
    NSURL *u = urlStr.length ? [NSURL URLWithString:urlStr] : nil;
    NSString *path = (u.path.length ? u.path : urlStr).lowercaseString;
    NSString *host = u.host.lowercaseString ?: @"";

    // Path is the most reliable signal for IG permalinks / deep links.
    if ([path containsString:@"/reel/"] || [path containsString:@"/reels/"] || [path containsString:@"clips_viewer"])
        return @"reel";
    if ([path containsString:@"/stories/"] || [path containsString:@"story_viewer"])
        return @"story";
    if ([path containsString:@"/p/"] || [path containsString:@"/tv/"] || [path containsString:@"media?id"])
        return @"post";
    if ([path containsString:@"audio_page"])
        return @"audio";

    // Content-type hints when the URL is opaque.
    if ([ct containsString:@"clip"] || [ct containsString:@"reel"])
        return @"reel";
    if ([ct containsString:@"story"])
        return @"story";
    if ([ct containsString:@"profile"] || [ct containsString:@"user"])
        return @"profile";
    if ([ct containsString:@"location"])
        return @"location";
    if ([ct containsString:@"note"])
        return @"note";
    if ([ct containsString:@"media_share"] || [ct containsString:@"felix"] || [ct containsString:@"clips"])
        return @"post";

    // A bare instagram.com/<handle> path (single component) is a profile share.
    if ([host containsString:@"instagram.com"]) {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        for (NSString *p in [path componentsSeparatedByString:@"/"])
            if (p.length)
                [parts addObject:p];
        if (parts.count == 1 && ![parts.firstObject containsString:@"."])
            return @"profile";
    }
    return nil;
}

// Whether a URL string looks like a fetchable preview image (CDN image host or
// image extension). Lets us recover a post cover even when the preview sits
// under an unhinted key the scorer wouldn't classify as a thumbnail.
static BOOL mgURLLooksLikeImage(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || !s.length)
        return NO;
    NSString *lower = s.lowercaseString;
    if (![lower hasPrefix:@"http"])
        return NO;
    NSString *pathPart = lower;
    NSRange q = [pathPart rangeOfString:@"?"];
    if (q.location != NSNotFound)
        pathPart = [pathPart substringToIndex:q.location];
    for (NSString *ext in @[ @".jpg", @".jpeg", @".png", @".webp", @".heic" ]) {
        if ([pathPart hasSuffix:ext])
            return YES;
    }
    // IG/FB image CDN hosts serve images even without an extension in the path.
    if (([lower containsString:@"cdninstagram.com"] || [lower containsString:@"fbcdn.net"]) && ([lower containsString:@".jpg"] || [lower containsString:@".webp"] || [lower containsString:@".heic"] || [lower containsString:@"=jpg"] || [lower containsString:@"stp="]))
        return YES;
    return NO;
}

// Depth-first hunt for the first image-looking URL anywhere under `obj` (strings,
// URLs, collections, and object ivars). Cycle-guarded; stops at the first hit.
static void mgCollectImageURL(id obj, int depth, NSMutableSet *visited, NSString **out) {
    if (*out || !obj || depth < 0)
        return;
    if ([obj isKindOfClass:[NSString class]]) {
        if (mgURLLooksLikeImage(obj))
            *out = obj;
        return;
    }
    if ([obj isKindOfClass:[NSURL class]]) {
        mgCollectImageURL([(NSURL *)obj absoluteString], depth, visited, out);
        return;
    }
    if ([obj isKindOfClass:[NSArray class]] || [obj isKindOfClass:[NSSet class]] || [obj isKindOfClass:[NSOrderedSet class]]) {
        for (id e in obj) {
            mgCollectImageURL(e, depth - 1, visited, out);
            if (*out)
                return;
        }
        return;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        for (id k in (NSDictionary *)obj) {
            mgCollectImageURL(((NSDictionary *)obj)[k], depth - 1, visited, out);
            if (*out)
                return;
        }
        return;
    }
    Class cls = [obj class];
    NSString *cn = NSStringFromClass(cls);
    if ([cn hasPrefix:@"NS"] || [cn hasPrefix:@"_NS"] || [cn hasPrefix:@"OS"] || [cn hasPrefix:@"__"])
        return;
    NSValue *box = [NSValue valueWithNonretainedObject:obj];
    if ([visited containsObject:box])
        return;
    [visited addObject:box];
    for (Class c = cls; c && c != [NSObject class]; c = class_getSuperclass(c)) {
        unsigned int n = 0;
        Ivar *list = class_copyIvarList(c, &n);
        for (unsigned int i = 0; i < n; i++) {
            const char *t = ivar_getTypeEncoding(list[i]);
            if (!t || t[0] != '@')
                continue;
            id v = object_getIvar(obj, list[i]);
            mgCollectImageURL(v, depth - 1, visited, out);
            if (*out) {
                free(list);
                return;
            }
        }
        if (list)
            free(list);
    }
}

#pragma mark - Snapshot builder

// Returns nil for system / placeholder / non-user rows.
// `threadContext` is the open chat when the message was seen. The caller reads
// it on the main thread, because the builder can run on a background queue and
// the active context is only updated on the main thread.
static NSDictionary *mgBuildSnapshotWithContext(id message, NSString *ownerHint, MGDirectThreadContext *threadContext) {
    NSString *sid = mgSidFromMessage(message);
    if (!sid.length)
        return nil;

    NSMutableDictionary *snap = [NSMutableDictionary dictionary];
    snap[@"sid"] = sid;
    if (ownerHint.length)
        snap[@"owner_pk"] = ownerHint;

    NSString *threadId = nil;
    @try {
        threadId = [message valueForKey:@"threadId"];
    } @catch (__unused id e) {
    }
    if (![threadId isKindOfClass:[NSString class]] || !threadId.length) {
        id meta = mgAnyIvar(message, "_metadata");
        threadId = mgStrIvar(meta, "_threadId") ?: mgStrIvar(meta, "_threadID");
    }
    if (threadId.length)
        snap[@"thread_id"] = threadId;

    // Stamp group-ness + title from the open thread's metadata when this capture
    // happens while the chat is foregrounded (the common case). Read-time
    // grouping falls back to a multi-sender heuristic when this isn't available.
    if (threadId.length) {
        MGDirectThreadContext *ctx = threadContext;
        if (ctx && [ctx.threadId isEqualToString:threadId]) {
            if (ctx.isGroup)
                snap[@"is_group"] = @YES;
            if (ctx.threadName.length)
                snap[@"thread_title"] = ctx.threadName;
        }
    }

    NSString *senderPk = mgSenderPkFromMessage(message);
    if (senderPk.length) {
        snap[@"sender_pk"] = senderPk;
        NSString *u = nil, *fn = nil, *pic = nil;
        mgResolveSenderInfo(senderPk, &u, &fn, &pic);
        if (u.length)
            snap[@"sender_username"] = u;
        if (fn.length)
            snap[@"sender_full_name"] = fn;
        if (pic.length)
            snap[@"sender_profile_pic_url"] = pic;
    }
    NSDate *sentAt = mgSentAtFromMessage(message);
    if (sentAt)
        snap[@"sent_at"] = sentAt;

    // Reply id can sit on metadata, on the message, or as a Pando-resolved value-key.
    @try {
        id meta = mgAnyIvar(message, "_metadata");
        NSString *replyId = nil;
        for (NSString *k in @[ @"_replyToMessageId", @"_replyMessageId",
                               @"_quotedMessageId", @"_repliedToMessageId",
                               @"_parentMessageId" ]) {
            NSString *v = mgStrIvar(meta, k.UTF8String) ?: mgStrIvar(message, k.UTF8String);
            if (v.length) {
                replyId = v;
                break;
            }
        }
        if (!replyId.length) {
            for (NSString *k in @[ @"replyToMessageId", @"replyMessageId",
                                   @"quotedMessageId", @"repliedToMessageId",
                                   @"reply_message_id" ]) {
                @try {
                    id v = [message valueForKey:k];
                    if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) {
                        replyId = v;
                        break;
                    }
                } @catch (__unused id e) {
                }
            }
        }
        if (replyId.length)
            snap[@"reply_to_id"] = replyId;
    } @catch (__unused id e) {
    }

    id content = mgAnyIvar(message, "_content")
                     ?: mgAnyIvar(message, "_messageContent")
                        ?
                        : mgAnyIvar(message, "_payload");
    if (!content) {
        @try {
            content = [message valueForKey:@"content"];
        } @catch (__unused id e) {
        }
    }
    if (!content) {
        snap[@"kind"] = @(MGDeletedMessageKindUnknown);
        return snap;
    }

    if (mgAnyIvar(content, "_threadActivity") || mgAnyIvar(content, "_messageTypeNotLocallyAvailable_placeholderTitle") || mgAnyIvar(content, "_messageTypeNotLocallyAvailable_placeholderMessage") || mgAnyIvar(content, "_expiredPlaceholder_messageContent")) {
        return nil;
    }

    MGDeletedMessageKind kind = MGDeletedMessageKindUnknown;
    NSString *text = nil, *mediaURL = nil, *thumbURL = nil;
    NSString *shareSubtype = nil, *shareAuthor = nil;
    int mediaScore = 0, thumbScore = 0;

    NSString *txt = mgStrIvar(content, "_text_string");
    if (txt.length) {
        kind = MGDeletedMessageKindText;
        text = txt;
    }

    // Media branch — photo / video / voice / gif / sticker.
    id media = mgAnyIvar(content, "_media");
    if (media) {
        id stickerPayload = mgAnyIvar(media, "_sticker") ?: mgTryObjectSelector(media, @"sticker");
        id instamadilloGif = mgTryObjectSelector(media, @"gif")
                                 ?: mgFindObjectWithClassNames(media, @[ @"IGDirectInstamadilloGif" ], 5);
        id giphy = mgAnyIvar(media, "_thirdPartyAnimatedMedia_gif")
                       ?: mgFindObjectWithClassNames(media, @[ @"IGGiphyGIFModel" ], 5);
        BOOL hasSemanticSticker = NO;
        BOOL semanticSticker = mgSemanticIsSticker(instamadilloGif ?: giphy, &hasSemanticSticker);
        if (!hasSemanticSticker)
            semanticSticker = mgBoolIvar(media, "_animatedMedia_isSticker", &hasSemanticSticker);

        NSMutableSet *vis = [NSMutableSet set];
        NSMutableSet<NSString *> *tokens = [NSMutableSet set];
        mgCollectIvarNames(media, 5, vis, tokens);

        if (stickerPayload || (hasSemanticSticker && semanticSticker))
            kind = MGDeletedMessageKindSticker;
        else if (instamadilloGif || giphy)
            kind = MGDeletedMessageKindGif;
        else if (mgSetContainsAny(tokens, @[ @"voice", @"audio" ]))
            kind = MGDeletedMessageKindVoice;
        else if (mgSetContainsAny(tokens, @[ @"sticker" ]))
            kind = MGDeletedMessageKindSticker;
        else if (mgSetContainsAny(tokens, @[ @"giphy", @"gif", @"animated" ]))
            kind = MGDeletedMessageKindGif;
        else if (mgSetContainsAny(tokens, @[ @"video", @"dashmanifest", @"playableurl" ]))
            kind = MGDeletedMessageKindVideo;
        else
            kind = MGDeletedMessageKindPhoto;

        if (kind == MGDeletedMessageKindGif || kind == MGDeletedMessageKindSticker) {
            NSString *explicitURL = mgURLStringValue(mgTryObjectSelector(instamadilloGif, @"gifURL"));
            if (!explicitURL.length)
                explicitURL = mgGiphyMediaURL(giphy);
            if (!explicitURL.length && stickerPayload)
                explicitURL = mgStickerMediaURL(stickerPayload);
            if (explicitURL.length) {
                mediaURL = explicitURL;
                mediaScore = 100;
            }
        }

        if (kind == MGDeletedMessageKindVoice) {
            double dur = 0;
            NSArray *wf = nil;
            mgScanVoiceMetadata(media, &dur, &wf);
            if (dur > 0)
                snap[@"duration"] = @(dur);
            if (wf.count)
                snap[@"waveform"] = wf;
        }

        // Visual media is an info wrapper. Its payload mirrors permanent media.
        id visualInfo = mgAnyIvar(media, "_visualMedia");
        id visualPayload = mgAnyIvar(visualInfo, "_media") ?: mgTryObjectSelector(visualInfo, @"media");
        if (visualInfo) {
            double viewMode = mgDoubleSelector(visualInfo, @"viewMode");
            snap[@"view_mode"] = @((NSInteger)viewMode);
            id stale = mgAnyIvar(visualInfo, "_mediaUrlGoesStaleDate") ?: mgTryObjectSelector(visualInfo, @"mediaUrlGoesStaleDate");
            if ([stale isKindOfClass:[NSDate class]])
                snap[@"media_url_stale_at"] = stale;
        }

        if (kind == MGDeletedMessageKindPhoto) {
            id permanent = mgAnyIvar(media, "_permanentMedia_permanentMedia");
            id photo = mgAnyIvar(permanent, "_photo_photo")
                           ?: mgAnyIvar(visualPayload, "_photo_photo");
            NSURL *photoURL = photo ? [MGUtils getPhotoUrl:photo] : nil;
            if (photoURL.absoluteString.length) {
                mediaURL = photoURL.absoluteString;
                mediaScore = 100;
            }
        }

        // IGVideo sits under _permanentMedia_permanentMedia, not on media.
        if (kind == MGDeletedMessageKindVideo) {
            id permanent = mgAnyIvar(media, "_permanentMedia_permanentMedia");
            id video = nil;
            id overlayPhoto = nil;
            if (permanent) {
                video = mgAnyIvar(permanent, "_video_video")
                            ?: mgAnyIvar(permanent, "_videoMemo_memoVideo");
                overlayPhoto = mgAnyIvar(permanent, "_video_overlayPhoto")
                                   ?: mgAnyIvar(permanent, "_videoMemo_videoMemoPhoto");
            }
            // visualMedia fallback — view-once flows.
            if (!video) {
                if (visualPayload) {
                    video = mgAnyIvar(visualPayload, "_video_video")
                                ?: mgAnyIvar(visualPayload, "_video");
                    if (!overlayPhoto)
                        overlayPhoto = mgAnyIvar(visualPayload, "_video_overlayPhoto")
                                           ?: mgAnyIvar(visualPayload, "_overlayPhoto");
                }
            }

            if (video) {
                NSData *manifestData = mgAnyIvar(video, "_dashManifestData");
                if ([manifestData isKindOfClass:[NSData class]] && manifestData.length) {
                    NSString *xml = [[NSString alloc] initWithData:manifestData encoding:NSUTF8StringEncoding];
                    NSArray<MGDashRepresentation *> *reps = [MGDashParser parseManifest:xml];
                    MGDashRepresentation *bestV = mgBestDashRepresentation(reps, YES);
                    MGDashRepresentation *bestA = mgBestDashRepresentation(reps, NO);
                    if (bestV.url.absoluteString.length) {
                        mediaURL = bestV.url.absoluteString;
                        mediaScore = 100;
                    }
                    // DASH video + audio are separate reps; muxed via MGMediaFFmpeg later.
                    if (bestA.url.absoluteString.length)
                        snap[@"audio_url"] = bestA.url.absoluteString;
                }
                if (!mediaURL.length) {
                    for (NSString *ivName in @[ @"_broadcastURL", @"_subtitleURL" ]) {
                        id v = mgAnyIvar(video, ivName.UTF8String);
                        if ([v isKindOfClass:[NSURL class]]) {
                            mediaURL = [(NSURL *)v absoluteString];
                            mediaScore = 90;
                            break;
                        }
                    }
                }
            }
            if (overlayPhoto) {
                NSString *t = nil;
                int ts = 0;
                NSString *m = nil;
                int ms = 0;
                mgScanForURLsRecursive(overlayPhoto, 4, &m, &ms, &t, &ts, @"thumbnail");
                NSString *picked = t.length ? t : m;
                if (picked.length) {
                    thumbURL = picked;
                    thumbScore = MAX(ts, ms);
                }
            }
        }

        mgScanForURLsRecursive(media, 5, &mediaURL, &mediaScore, &thumbURL, &thumbScore, @"media");
    }

    // Some XMA and outgoing layouts keep animated media outside `_media`.
    if (kind == MGDeletedMessageKindUnknown) {
        id animated = mgFindObjectWithClassNames(content, @[ @"IGDirectInstamadilloGif", @"IGGiphyGIFModel" ], 5);
        if (animated) {
            BOOL foundSticker = NO;
            kind = mgSemanticIsSticker(animated, &foundSticker) && foundSticker
                       ? MGDeletedMessageKindSticker
                       : MGDeletedMessageKindGif;
            mediaURL = mgURLStringValue(mgTryObjectSelector(animated, @"gifURL"));
            if (!mediaURL.length)
                mediaURL = mgGiphyMediaURL(animated);
            if (mediaURL.length)
                mediaScore = 100;
            mgScanForURLsRecursive(animated, 4, &mediaURL, &mediaScore, &thumbURL, &thumbScore, @"animatedMedia");
        }
    }

    // Reshare branch.
    id reshare = mgAnyIvar(content, "_reshare_attachment");
    if (reshare && kind == MGDeletedMessageKindUnknown) {
        kind = MGDeletedMessageKindShare;
        mgScanForURLsRecursive(reshare, 5, &mediaURL, &mediaScore, &thumbURL, &thumbScore, @"reshare");
        text = mgStrIvar(content, "_reshare_comment");
        if (!text.length)
            text = mgExtractShareTitle(reshare);
        if (!text.length)
            text = mgTryStringSelectors(reshare,
                                         @[ @"caption", @"captionText", @"title", @"headline", @"summary",
                                            @"name", @"username", @"text" ]);
        if (!mediaURL.length) {
            NSString *u = mgTryURLSelectors(reshare,
                                             @[ @"webURL", @"shareURL", @"deepLink", @"url", @"mediaURL", @"playableURL" ]);
            if (u.length)
                mediaURL = u;
        }
        shareAuthor = mgTryStringSelectors(reshare, @[ @"username", @"ownerUsername", @"name" ]);
    }

    // Link branch — IGDirectLinkContext has direct ivars.
    id link = mgAnyIvar(content, "_link_linkContext");
    if (link && kind == MGDeletedMessageKindUnknown) {
        kind = MGDeletedMessageKindLink;
        id u = mgAnyIvar(link, "_url");
        id imgU = mgAnyIvar(link, "_imageURL");
        if ([u isKindOfClass:[NSURL class]])
            mediaURL = [(NSURL *)u absoluteString];
        if ([imgU isKindOfClass:[NSURL class]])
            thumbURL = [(NSURL *)imgU absoluteString];
        NSString *title = mgStrIvar(link, "_title");
        NSString *summary = mgStrIvar(link, "_summary");
        NSString *comment = mgStrIvar(content, "_link_commentText");
        NSMutableArray *parts = [NSMutableArray array];
        if (comment.length)
            [parts addObject:comment];
        if (title.length)
            [parts addObject:title];
        if (summary.length)
            [parts addObject:summary];
        if (!parts.count && mediaURL.length)
            [parts addObject:mediaURL];
        if (parts.count)
            text = [parts componentsJoinedByString:@"\n"];
    }

    // XMA — Pando-backed wrapper. IGDirectXMA has zero ivars; data comes
    // via valueForKey on names mirroring IGDirectXMABuilder / IGDirectXMAShareBuilder.
    if (kind == MGDeletedMessageKindUnknown) {
        id xmaLike = mgAnyIvar(content, "_xma")
                         ?: mgAnyIvar(content, "_bloksXMA")
                            ?
                        : mgAnyIvar(content, "_pollMessage")
                            ?
                            : mgAnyIvar(content, "_progressiveImage");
        if (xmaLike) {
            NSString *xmaContentType = nil;
            @try {
                id v = [xmaLike valueForKey:@"contentType"];
                if ([v isKindOfClass:[NSString class]])
                    xmaContentType = [(NSString *)v lowercaseString];
            } @catch (__unused id e) {
            }

            // Audio share heuristic — generic_xma with playableAudioURL or /reels_audio_page targetURL.
            BOOL isAudio = NO;
            @try {
                id items = [xmaLike valueForKey:@"xmaItems"];
                id first = ([items isKindOfClass:[NSArray class]] && [items count] > 0) ? [items firstObject] : nil;
                if (first) {
                    id pa = [first valueForKey:@"playableAudioURL"];
                    if ([pa isKindOfClass:[NSURL class]] && [(NSURL *)pa absoluteString].length)
                        isAudio = YES;
                    if (!isAudio) {
                        id tgt = [first valueForKey:@"targetURL"];
                        NSString *tgtStr = [tgt isKindOfClass:[NSURL class]] ? [(NSURL *)tgt absoluteString]
                                                                             : ([tgt isKindOfClass:[NSString class]] ? tgt : nil);
                        if ([tgtStr.lowercaseString containsString:@"reels_audio_page"] || [tgtStr.lowercaseString containsString:@"audio_page"])
                            isAudio = YES;
                    }
                }
            } @catch (__unused id e) {
            }

            if (isAudio)
                kind = MGDeletedMessageKindAudioShare;
            else if ([xmaContentType isEqualToString:@"xma_link"])
                kind = MGDeletedMessageKindLink;
            else
                kind = MGDeletedMessageKindShare;

            // Real share payload sits on xmaItems[0] (IGDirectXMAShare).
            NSMutableArray *probeTargets = [NSMutableArray arrayWithObject:xmaLike];
            @try {
                id items = [xmaLike valueForKey:@"xmaItems"];
                if ([items isKindOfClass:[NSArray class]]) {
                    for (id it in (NSArray *)items)
                        if (it)
                            [probeTargets addObject:it];
                }
            } @catch (__unused id e) {
            }
            @
            try {
                id meta = [xmaLike valueForKey:@"metadata"];
                if (meta && meta != [NSNull null])
                    [probeTargets addObject:meta];
            } @catch (__unused id e) {
            }

            NSString * (^pickStr)(id, NSArray<NSString *> *) = ^NSString *(id obj, NSArray<NSString *> *keys) {
                for (NSString *k in keys) {
                    @try {
                        id v = [obj valueForKey:k];
                        if (!v || v == [NSNull null])
                            continue;
                        if ([v isKindOfClass:[NSAttributedString class]])
                            v = [(NSAttributedString *)v string];
                        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0 && !mgIsDescriptionFallback(v))
                            return v;
                    } @catch (__unused id e) {
                    }
                }
                return nil;
            };
            NSString * (^pickURL)(id, NSArray<NSString *> *) = ^NSString *(id obj, NSArray<NSString *> *keys) {
                for (NSString *k in keys) {
                    @try {
                        id v = [obj valueForKey:k];
                        if (!v || v == [NSNull null])
                            continue;
                        if ([v isKindOfClass:[NSURL class]]) {
                            NSString *s = [(NSURL *)v absoluteString];
                            if (s.length)
                                return s;
                        }
                        if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                            return v;
                    } @catch (__unused id e) {
                    }
                }
                return nil;
            };

            // IGDirectXMAShareBuilder mirror keys. Author (the shared content's
            // owner) and caption are pulled separately so the card can show
            // "@author" as the title and the caption underneath.
            NSArray<NSString *> *authorKeys = @[
                @"headerTitleText", @"quotedAttributionText", @"groupName",
                @"overlayTitle", @"titleText"
            ];
            NSArray<NSString *> *captionKeys = @[
                @"captionBodyText", @"subtitleText", @"headerSubtitleText",
                @"footerBodyText", @"overlayDescription", @"overlayText",
                @"quotedCaptionBodyText", @"quotedTitleText", @"targetURLTitle",
                @"caption", @"text", @"summary", @"description", @"title"
            ];
            // Audio: prefer .mp4 (download/play); others: targetURL (in-app open).
            NSArray<NSString *> *mediaKeys = (kind == MGDeletedMessageKindAudioShare)
                                                 ? @[ @"playableAudioURL", @"playableURL", @"accessoryPlayableURL",
                                                      @"fullSizeURL", @"targetURL",
                                                      @"webURL", @"shareURL", @"deepLink", @"url", @"mediaURL" ]
                                                 : @[ @"targetURL",
                                                      @"playableURL", @"playableAudioURL",
                                                      @"accessoryPlayableURL", @"fullSizeURL",
                                                      @"webURL", @"shareURL", @"deepLink", @"url", @"mediaURL" ];
            NSArray<NSString *> *thumbKeys = @[
                @"previewURL", @"accessoryPreviewURL", @"previewMaskURL",
                @"previewIgImageURL",
                @"thumbnailURL", @"posterURL", @"imageURL"
            ];

            for (id obj in probeTargets) {
                NSString *a = pickStr(obj, authorKeys);
                if (a.length) {
                    shareAuthor = a;
                    break;
                }
            }
            NSMutableArray *captionParts = [NSMutableArray array];
            for (id obj in probeTargets) {
                NSString *t = pickStr(obj, captionKeys);
                if (t.length && ![t isEqualToString:shareAuthor] && ![captionParts containsObject:t]) {
                    [captionParts addObject:t];
                }
                if (captionParts.count >= 2)
                    break;
            }
            if (!text.length && captionParts.count)
                text = [captionParts componentsJoinedByString:@"\n"];
            // No caption found — fall back to the author so the row isn't blank
            // and stays searchable.
            if (!text.length && shareAuthor.length)
                text = shareAuthor;

            for (id obj in probeTargets) {
                if (!mediaURL.length) {
                    NSString *u = pickURL(obj, mediaKeys);
                    if (u.length) {
                        mediaURL = u;
                        mediaScore = 70;
                    }
                }
                if (!thumbURL.length) {
                    NSString *u = pickURL(obj, thumbKeys);
                    if (u.length) {
                        thumbURL = u;
                        thumbScore = 70;
                    }
                }
                if (mediaURL.length && thumbURL.length)
                    break;
            }

            mgScanForURLsRecursive(xmaLike, 5, &mediaURL, &mediaScore, &thumbURL, &thumbScore, @"xma");

            // Recover a post cover the scorer may have missed: if we still have no
            // thumbnail, hunt for the first image-looking URL anywhere in the XMA.
            if (!thumbURL.length) {
                NSMutableSet *seen = [NSMutableSet set];
                NSString *img = nil;
                mgCollectImageURL(xmaLike, 5, seen, &img);
                if (img.length) {
                    thumbURL = img;
                    thumbScore = 50;
                }
            }

            // Unwrap IG/FB outbound redirector — `l.instagram.com/?u=<real>`.
            if (kind == MGDeletedMessageKindLink && mediaURL.length) {
                NSURL *u = [NSURL URLWithString:mediaURL];
                NSString *host = u.host.lowercaseString;
                if ([host isEqualToString:@"l.instagram.com"] || [host isEqualToString:@"l.facebook.com"] || [host isEqualToString:@"lm.facebook.com"]) {
                    NSURLComponents *comps = [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO];
                    for (NSURLQueryItem *q in comps.queryItems) {
                        if ([q.name isEqualToString:@"u"] && q.value.length) {
                            mediaURL = q.value;
                            break;
                        }
                    }
                }
            }

            if (kind == MGDeletedMessageKindShare) {
                shareSubtype = mgShareSubtypeFromTarget(mediaURL, xmaContentType);
            }
        }
    }

    if (kind == MGDeletedMessageKindUnknown && text.length)
        kind = MGDeletedMessageKindText;

    // Reshare and other non-XMA share paths don't carry a content type, but the
    // target URL alone is usually enough to classify the subtype.
    if (kind == MGDeletedMessageKindShare && !shareSubtype.length) {
        shareSubtype = mgShareSubtypeFromTarget(mediaURL, nil);
    }

    snap[@"kind"] = @(kind);
    if (text.length)
        snap[@"text"] = text;
    if (mediaURL.length)
        snap[@"media_url"] = mediaURL;
    if (thumbURL.length)
        snap[@"thumb_url"] = thumbURL;
    if (shareSubtype.length)
        snap[@"share_subtype"] = shareSubtype;
    if (shareAuthor.length)
        snap[@"share_author"] = shareAuthor;
    return snap;
}

// Off the main thread there is no safe way to read the open chat, so the
// snapshot is built without it.
static NSDictionary *mgBuildSnapshot(id message, NSString *ownerHint) {
    MGDirectThreadContext *threadContext = NSThread.isMainThread ? MGDirectActiveThreadContext() : nil;
    return mgBuildSnapshotWithContext(message, ownerHint, threadContext);
}

#pragma mark - Media download

// Pre-downloads for messages that haven't been unsent yet. A backlog can
// deliver many of them at once, so only a few run at a time and the rest wait
// their turn. Downloads for a real unsend don't go through this.
static const long kMGStagedDownloadSlots = 2;
static const NSTimeInterval kMGStagedDownloadSlotTimeout = 180;

static void mgRunStagedDownload(void (^start)(dispatch_block_t done)) {
    static dispatch_queue_t gate;
    static dispatch_semaphore_t slots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gate = dispatch_queue_create("com.martygram.deletedmessages.staged-gate",
                                     dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        slots = dispatch_semaphore_create(kMGStagedDownloadSlots);
    });
    dispatch_async(gate, ^{
        dispatch_semaphore_wait(slots, DISPATCH_TIME_FOREVER);
        NSObject *lock = [NSObject new];
        __block BOOL released = NO;
        dispatch_block_t done = ^{
            @synchronized(lock) {
                if (released)
                    return;
                released = YES;
            }
            dispatch_semaphore_signal(slots);
        };
        // A download that never reports back must not hold its slot forever.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kMGStagedDownloadSlotTimeout * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), done);
        dispatch_async(mgDownloadQueue(), ^{
            start(done);
        });
    });
}

// Tiny helper: download a URL into a temp file synchronously on the
// download queue. Used during video+audio mux. Completion is dispatched on
// the same queue that called us so we can chain steps.
static void mgDownloadToTempFile(NSURL *url, void (^done)(NSURL *file, NSError *err)) {
    if (!url) {
        done(nil, [NSError errorWithDomain:@"MGDM" code:0 userInfo:nil]);
        return;
    }
    [[mgSharedSession() dataTaskWithURL:url
                       completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                           if (err || !data.length) {
                               done(nil, err);
                               return;
                           }
                           NSString *ext = url.pathExtension.length ? url.pathExtension : @"bin";
                           NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                                                                       [NSString stringWithFormat:@"mg_dm_%@.%@", [NSUUID UUID].UUIDString, ext]];
                           if (![data writeToFile:tmp atomically:YES]) {
                               done(nil, [NSError errorWithDomain:@"MGDM" code:1 userInfo:nil]);
                               return;
                           }
                           done([NSURL fileURLWithPath:tmp], nil);
                       }] resume];
}

static BOOL mgAttachStagedPathToFinalizedMessage(NSString *relativePath,
                                                  NSString *messageId,
                                                  NSString *ownerPk,
                                                  BOOL isThumbnail,
                                                  NSString *mimeType) {
    if (!relativePath.length || !messageId.length || !ownerPk.length)
        return NO;
    for (MGDeletedMessage *m in [MGDeletedMessagesStorage allMessagesForOwnerPK:ownerPk]) {
        if (![m.messageId isEqualToString:messageId])
            continue;
        NSString *promoted = [MGDeletedMessagesStorage promoteStagedRelativePath:relativePath
                                                                        messageId:messageId
                                                                          ownerPK:ownerPk
                                                                        thumbnail:isThumbnail];
        if (!promoted.length)
            return NO;
        if (isThumbnail)
            m.thumbnailPath = promoted;
        else {
            m.mediaPath = promoted;
            if (mimeType.length)
                m.mediaMimeType = mimeType;
        }
        return [MGDeletedMessagesStorage saveMessage:m forOwnerPK:ownerPk];
    }
    return NO;
}

static BOOL mgPersistStagedPath(NSString *relativePath,
                                 NSString *messageId,
                                 NSString *ownerPk,
                                 BOOL isThumbnail,
                                 NSString *mimeType) {
    NSString *key = isThumbnail ? @"staged_thumbnail_path" : @"staged_media_path";
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithObject:relativePath forKey:key];
    if (!isThumbnail && mimeType.length)
        values[@"media_mime"] = mimeType;
    BOOL patched = [MGDeletedMessagesStorage patchPendingCandidateForMessageId:messageId
                                                                         values:values
                                                                        ownerPK:ownerPk];
    BOOL attached = mgAttachStagedPathToFinalizedMessage(relativePath, messageId, ownerPk, isThumbnail, mimeType);
    return patched || attached;
}

// DASH video reps are silent — download video + audio reps and mux to mp4.
static void mgDownloadAndMuxVideo(NSString *videoURL, NSString *audioURL,
                                   NSString *messageId, NSString *ownerPk,
                                   BOOL staged) {
    if (!videoURL.length || !messageId.length)
        return;
    if (!audioURL.length || ![MGMediaFFmpeg isAvailable])
        return;
    NSURL *vURL = [NSURL URLWithString:videoURL];
    NSURL *aURL = [NSURL URLWithString:audioURL];
    if (!vURL || !aURL)
        return;
    NSString *fname = staged
                          ? [MGDeletedMessagesStorage reserveRelativeStagedMediaPathForMessageId:messageId extension:@"mp4" ownerPK:ownerPk thumbnail:NO]
                          : [MGDeletedMessagesStorage reserveRelativeMediaPathForMessageId:messageId extension:@"mp4" ownerPK:ownerPk];
    NSString *abs = staged
                        ? [MGDeletedMessagesStorage absoluteStagedPathForRelativePath:fname ownerPK:ownerPk]
                        : [MGDeletedMessagesStorage absolutePathForRelativePath:fname ownerPK:ownerPk];
    if (!abs.length)
        return;
    if ([[NSFileManager defaultManager] fileExistsAtPath:abs]) {
        if (!staged || mgPersistStagedPath(fname, messageId, ownerPk, NO, @"video/mp4"))
            return;
        [[NSFileManager defaultManager] removeItemAtPath:abs error:nil];
    }

    void (^start)(dispatch_block_t) = ^(dispatch_block_t done) {
        __block NSURL *vFile = nil, *aFile = nil;
        dispatch_semaphore_t sema = dispatch_semaphore_create(0);
        mgDownloadToTempFile(vURL, ^(NSURL *f, NSError *e) {
            if (!e)
                vFile = f;
            dispatch_semaphore_signal(sema);
        });
        dispatch_semaphore_wait(sema, DISPATCH_TIME_FOREVER);
        mgDownloadToTempFile(aURL, ^(NSURL *f, NSError *e) {
            if (!e)
                aFile = f;
            dispatch_semaphore_signal(sema);
        });
        dispatch_semaphore_wait(sema, DISPATCH_TIME_FOREVER);
        if (!vFile || !aFile) {
            if (vFile)
                [[NSFileManager defaultManager] removeItemAtURL:vFile error:nil];
            if (aFile)
                [[NSFileManager defaultManager] removeItemAtURL:aFile error:nil];
            if (done)
                done();
            return;
        }
        [MGMediaFFmpeg mergeVideoFileURL:vFile
                             audioFileURL:aFile
                        preferredBasename:messageId
                        estimatedDuration:0
                                    width:0
                                   height:0
                            sourceBitrate:0
                                 progress:nil
                               completion:^(NSURL *outURL, NSError *err) {
                                   if (done)
                                       done();
                                   [[NSFileManager defaultManager] removeItemAtURL:vFile error:nil];
                                   [[NSFileManager defaultManager] removeItemAtURL:aFile error:nil];
                                   if (err || !outURL)
                                       return;
                                   NSFileManager *fm = [NSFileManager defaultManager];
                                   if ([fm fileExistsAtPath:abs]) {
                                       [fm removeItemAtURL:outURL error:nil];
                                   } else if (![fm moveItemAtURL:outURL toURL:[NSURL fileURLWithPath:abs] error:nil]) {
                                       return;
                                   }
                                   if (staged) {
                                       if (!mgPersistStagedPath(fname, messageId, ownerPk, NO, @"video/mp4")) {
                                           [fm removeItemAtPath:abs error:nil];
                                       }
                                       return;
                                   }
                                   for (MGDeletedMessage *m in [MGDeletedMessagesStorage allMessagesForOwnerPK:ownerPk]) {
                                       if (![m.messageId isEqualToString:messageId])
                                           continue;
                                       m.mediaPath = fname;
                                       [MGDeletedMessagesStorage saveMessage:m forOwnerPK:ownerPk];
                                       break;
                                   }
                               }
                                cancelOut:nil];
    };
    if (staged) {
        mgRunStagedDownload(start);
    } else {
        dispatch_async(mgDownloadQueue(), ^{
            start(nil);
        });
    }
}

static void mgDownloadMedia(NSString *urlString, NSString *messageId,
                             NSString *ownerPk, BOOL isThumbnail,
                             MGDeletedMessageKind kind, BOOL staged) {
    if (!urlString.length || !messageId.length)
        return;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url)
        return;

    NSString *ext = url.pathExtension.length
                        ? url.pathExtension
                        : ((isThumbnail || kind == MGDeletedMessageKindPhoto) ? @"jpg" : @"bin");
    // Voice notes are served with a video container extension (.mp4) even though
    // they are audio-only. Force an audio extension so the file is typed as audio
    // everywhere downstream (preview player, share, save).
    if (!isThumbnail && kind == MGDeletedMessageKindVoice) {
        ext = @"m4a";
    }
    NSString *fname = staged
                          ? [MGDeletedMessagesStorage reserveRelativeStagedMediaPathForMessageId:messageId extension:ext ownerPK:ownerPk thumbnail:isThumbnail]
                          : (isThumbnail
                                 ? [NSString stringWithFormat:@"thumb_%@.%@", messageId, ext]
                                 : [MGDeletedMessagesStorage reserveRelativeMediaPathForMessageId:messageId extension:ext ownerPK:ownerPk]);
    NSString *abs = staged
                        ? [MGDeletedMessagesStorage absoluteStagedPathForRelativePath:fname ownerPK:ownerPk]
                        : [MGDeletedMessagesStorage absolutePathForRelativePath:fname ownerPK:ownerPk];
    if (!abs.length)
        return;
    if ([[NSFileManager defaultManager] fileExistsAtPath:abs]) {
        if (!staged || mgPersistStagedPath(fname, messageId, ownerPk, isThumbnail, nil))
            return;
        [[NSFileManager defaultManager] removeItemAtPath:abs error:nil];
    }

    void (^handle)(NSData *, NSURLResponse *, NSError *) = ^(NSData *data, NSURLResponse *resp, NSError *err) {
        if (err || !data.length)
            return;
        NSString *detectedExt = MGFileExtensionForMediaResponse(data, resp, url);
        if (!detectedExt.length)
            detectedExt = ext;
        if (!isThumbnail && kind == MGDeletedMessageKindVoice)
            detectedExt = @"m4a";
        NSString *writeName = fname;
        NSString *writePath = abs;
        if (![detectedExt.lowercaseString isEqualToString:ext.lowercaseString]) {
            writeName = staged
                            ? [MGDeletedMessagesStorage reserveRelativeStagedMediaPathForMessageId:messageId extension:detectedExt ownerPK:ownerPk thumbnail:isThumbnail]
                            : (isThumbnail
                                   ? [NSString stringWithFormat:@"thumb_%@.%@", messageId, detectedExt]
                                   : [MGDeletedMessagesStorage reserveRelativeMediaPathForMessageId:messageId extension:detectedExt ownerPK:ownerPk]);
            writePath = staged
                            ? [MGDeletedMessagesStorage absoluteStagedPathForRelativePath:writeName ownerPK:ownerPk]
                            : [MGDeletedMessagesStorage absolutePathForRelativePath:writeName ownerPK:ownerPk];
        }
        if (![data writeToFile:writePath atomically:YES])
            return;
        NSString *mimeType = MGMIMETypeForImageFormat(MGImageFormatForData(data)) ?: resp.MIMEType;
        if (staged) {
            if (!mgPersistStagedPath(writeName, messageId, ownerPk, isThumbnail, mimeType)) {
                [[NSFileManager defaultManager] removeItemAtPath:writePath error:nil];
            }
            return;
        }
        for (MGDeletedMessage *m in [MGDeletedMessagesStorage allMessagesForOwnerPK:ownerPk]) {
            if (![m.messageId isEqualToString:messageId])
                continue;
            if (isThumbnail)
                m.thumbnailPath = writeName;
            else {
                m.mediaPath = writeName;
                m.mediaMimeType = mimeType;
            }
            [MGDeletedMessagesStorage saveMessage:m forOwnerPK:ownerPk];
            break;
        }
    };
    void (^start)(dispatch_block_t) = ^(dispatch_block_t done) {
        NSURLSessionDataTask *task = [mgSharedSession() dataTaskWithURL:url
                                                       completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                                                           handle(data, resp, err);
                                                           if (done)
                                                               done();
                                                       }];
        [task resume];
    };
    if (staged) {
        mgRunStagedDownload(start);
    } else {
        dispatch_async(mgDownloadQueue(), ^{
            start(nil);
        });
    }
}

static BOOL mgURLIsGiphy(NSString *urlString) {
    NSString *host = urlString.length ? [NSURL URLWithString:urlString].host.lowercaseString : nil;
    return [host isEqualToString:@"giphy.com"] || [host hasSuffix:@".giphy.com"];
}

static void mgStageRecoverySnapshot(NSDictionary *snapshot, NSString *ownerPk) {
    NSString *messageId = snapshot[@"sid"];
    if (!messageId.length || !ownerPk.length)
        return;
    MGDeletedMessageKind kind = (MGDeletedMessageKind)[snapshot[@"kind"] integerValue];
    BOOL disappearing = [snapshot[@"view_mode"] isKindOfClass:[NSNumber class]];
    if (!disappearing && kind != MGDeletedMessageKindGif && kind != MGDeletedMessageKindSticker)
        return;
    NSString *mediaURL = snapshot[@"media_url"];
    NSString *audioURL = snapshot[@"audio_url"];
    // Giphy links are permanent, so a GIF or sticker served from Giphy can be
    // downloaded when it is actually unsent.
    if (!disappearing && mgURLIsGiphy(mediaURL))
        return;
    if (kind == MGDeletedMessageKindVideo && mediaURL.length && audioURL.length) {
        mgDownloadAndMuxVideo(mediaURL, audioURL, messageId, ownerPk, YES);
    } else if (mediaURL.length) {
        mgDownloadMedia(mediaURL, messageId, ownerPk, NO, kind, YES);
    }
    NSString *thumbnailURL = snapshot[@"thumb_url"];
    if (thumbnailURL.length)
        mgDownloadMedia(thumbnailURL, messageId, ownerPk, YES, kind, YES);
}

#pragma mark - Per-thread fallback (covers foreground threads in IG's _cache)

static id mgDirectCacheFromApplicator(id applicator) {
    if (!applicator)
        return nil;
    @try {
        Ivar iv = class_getInstanceVariable([applicator class], "_cache");
        return iv ? object_getIvar(applicator, iv) : nil;
    } @catch (__unused id e) {
        return nil;
    }
}

// `applicator._cache.threadClientStateForThreadId:tid` returns an
// IGDirectThreadClientState whose `_messagesByServerId` ivar is a dict
// keyed by sid → IGDirectMessage. Direct ivar read skips method dispatch.
static id mgFallbackLookupMessage(id applicator, NSString *sid, NSString *threadId) {
    if (!applicator || !sid.length || !threadId.length)
        return nil;
    @try {
        id cache = mgDirectCacheFromApplicator(applicator);
        if (!cache)
            return nil;
        id state = nil;
        SEL sel = NSSelectorFromString(@"threadClientStateForThreadId:");
        if ([cache respondsToSelector:sel]) {
            state = ((id (*)(id, SEL, id))objc_msgSend)(cache, sel, threadId);
        } else {
            id states = mgAnyIvar(cache, "_threadClientStateByThreadIds");
            if ([states isKindOfClass:[NSDictionary class]])
                state = states[threadId];
        }
        if (!state)
            return nil;
        for (Class c = [state class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            Ivar di = class_getInstanceVariable(c, "_messagesByServerId");
            if (!di)
                continue;
            id dict = object_getIvar(state, di);
            if ([dict isKindOfClass:[NSDictionary class]])
                return ((NSDictionary *)dict)[sid];
            break;
        }
    } @catch (__unused id e) {
    }
    return nil;
}

static id mgFindMessageInFetchedThread(id value, NSString *sid, NSInteger depth, NSMutableSet *visited) {
    if (!value || !sid.length || depth < 0)
        return nil;
    NSValue *identity = [NSValue valueWithNonretainedObject:value];
    if ([visited containsObject:identity])
        return nil;
    [visited addObject:identity];
    if ([mgSidFromMessage(value) isEqualToString:sid])
        return value;
    if ([value isKindOfClass:[NSDictionary class]]) {
        id direct = value[sid];
        if (direct)
            return direct;
        for (id child in [value allValues]) {
            id found = mgFindMessageInFetchedThread(child, sid, depth - 1, visited);
            if (found)
                return found;
        }
        return nil;
    }
    if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] || [value isKindOfClass:[NSOrderedSet class]]) {
        for (id child in value) {
            id found = mgFindMessageInFetchedThread(child, sid, depth - 1, visited);
            if (found)
                return found;
        }
        return nil;
    }
    for (NSString *name in @[ @"_messagesByServerId", @"_messages", @"_publishedMessages", @"_messageList" ]) {
        id child = mgAnyIvar(value, name.UTF8String);
        id found = mgFindMessageInFetchedThread(child, sid, depth - 1, visited);
        if (found)
            return found;
    }
    return nil;
}

#pragma mark - Public hooks

// Pre-capturing a message means building a snapshot (deep ivar and URL walks)
// and staging media. Instagram applies a sync backlog message by message on the
// main thread, so that work is queued here and done on mgCaptureQueue instead.
// Unsends are finalized on the same serial queue, and a message's insert is
// always queued before its unsend, so the candidate is saved before the unsend
// looks for it. Until then the weak ref below still resolves the live message.

static NSMutableArray<NSArray *> *mgInsertJobs;
static BOOL mgInsertDrainScheduled;

static NSObject *mgInsertJobsLock(void) {
    static NSObject *o;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        o = [NSObject new];
    });
    return o;
}

static void mgSaveCandidateForMessage(id message, NSString *ownerPk, NSString *threadId, MGDirectThreadContext *threadContext) {
    @try {
        NSMutableDictionary *snapshot = [mgBuildSnapshotWithContext(message, ownerPk, threadContext) mutableCopy];
        if (!snapshot[@"thread_id"] && threadId.length)
            snapshot[@"thread_id"] = threadId;
        if (snapshot.count) {
            [MGDeletedMessagesStorage savePendingCandidateSnapshot:mgJSONSafeSnapshot(snapshot) forOwnerPK:ownerPk];
            mgStageRecoverySnapshot(snapshot, ownerPk);
        }
    } @catch (__unused id e) {
    }
}

static void mgDrainInsertJobs(void) {
    for (;;) {
        NSArray<NSArray *> *batch = nil;
        @synchronized(mgInsertJobsLock()) {
            if (!mgInsertJobs.count) {
                mgInsertDrainScheduled = NO;
                return;
            }
            batch = mgInsertJobs;
            mgInsertJobs = [NSMutableArray array];
        }
        for (NSArray *job in batch) {
            @autoreleasepool {
                id threadId = job[2], context = job[3];
                mgSaveCandidateForMessage(job[0], job[1], threadId == NSNull.null ? nil : threadId,
                                           context == NSNull.null ? nil : context);
            }
        }
    }
}

// Leaving the foreground is the last point the app reliably runs. Queued
// captures are finished and written out under a background task, so messages
// that arrived just before the app was closed keep their candidates.
static void mgObserveBackgroundForInsertJobsOnce(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *note) {
                                                        UIApplication *app = UIApplication.sharedApplication;
                                                        __block UIBackgroundTaskIdentifier task = UIBackgroundTaskInvalid;
                                                        void (^finish)(void) = ^{
                                                            if (task == UIBackgroundTaskInvalid)
                                                                return;
                                                            [app endBackgroundTask:task];
                                                            task = UIBackgroundTaskInvalid;
                                                        };
                                                        task = [app beginBackgroundTaskWithName:@"com.martygram.deletedmessages.capture"
                                                                              expirationHandler:finish];
                                                        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                                                            dispatch_sync(mgCaptureQueue(), ^{
                                                                mgDrainInsertJobs();
                                                            });
                                                            [MGDeletedMessagesStorage flushPendingStores];
                                                            dispatch_async(dispatch_get_main_queue(), finish);
                                                        });
                                                    }];
    });
}

static void mgEnqueueCandidateCapture(id message, NSString *ownerPk, NSString *threadId) {
    mgObserveBackgroundForInsertJobsOnce();
    NSArray *job = @[ message, [ownerPk copy], threadId.length ? [threadId copy] : NSNull.null,
                      MGDirectActiveThreadContext() ?: NSNull.null ];
    BOOL schedule = NO;
    @synchronized(mgInsertJobsLock()) {
        if (!mgInsertJobs)
            mgInsertJobs = [NSMutableArray array];
        [mgInsertJobs addObject:job];
        if (!mgInsertDrainScheduled) {
            mgInsertDrainScheduled = YES;
            schedule = YES;
        }
    }
    if (!schedule)
        return;
    // Utility QoS keeps a backlog from competing with Instagram's UI for CPU.
    // An unsend queued behind it raises the queue's priority while it waits.
    dispatch_block_t drain = dispatch_block_create_with_qos_class(DISPATCH_BLOCK_ENFORCE_QOS_CLASS, QOS_CLASS_UTILITY, 0, ^{
        mgDrainInsertJobs();
    });
    dispatch_async(mgCaptureQueue(), drain);
}

// Disappearing and view-once media, and stickers, whose links can expire before
// an unsend. Mirrors what mgStageRecoverySnapshot stages, using only direct
// ivar reads so it stays cheap on the main thread.
static BOOL mgMessageHasExpiringMedia(id message) {
    @try {
        id content = mgAnyIvar(message, "_content") ?: mgAnyIvar(message, "_messageContent") ?: mgAnyIvar(message, "_payload");
        if (!content) {
            @try {
                content = [message valueForKey:@"content"];
            } @catch (__unused id e) {
            }
        }
        id media = mgAnyIvar(content, "_media");
        if (!media)
            return NO;
        return mgAnyIvar(media, "_visualMedia") || mgAnyIvar(media, "_sticker") || mgTryObjectSelector(media, @"sticker");
    } @catch (__unused id e) {
        // Unknown shape: capture it rather than risk losing it.
        return YES;
    }
}

void mgDMCaptureNoteInsert(id message, NSString *ownerPk, NSString *threadId, MGDMCandidateMode candidateMode) {
    if (!message)
        return;
    @autoreleasepool {
        @try {
            NSString *sid = mgSidFromMessage(message);
            if (!sid.length)
                return;
            @synchronized(mgMessageRefsLock()) {
                [mgMessageRefs() setObject:message forKey:sid];
            }
            // Never stage a recovery/log candidate for a message the protected
            // account sent — ownerPk is always the local installer, so the sender
            // is what has to be checked here.
            NSString *senderPk = mgSenderPkFromMessage(message);
            MGRegisterProtectedAccountIdentity(senderPk, MGUsernameFromMediaObject(message));
            if (MGIsProtectedPK(senderPk))
                return;
            BOOL capture = candidateMode == MGDMCandidateModeAll
                           || (candidateMode == MGDMCandidateModeExpiringMediaOnly && mgMessageHasExpiringMedia(message));
            if (capture && ownerPk.length)
                mgEnqueueCandidateCapture(message, ownerPk, threadId);
        } @catch (__unused id e) {
        }
    }
}

static NSString *mgExtractKeySid(id key) {
    if (!key)
        return nil;
    @try {
        for (Class c = [key class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            Ivar iv = class_getInstanceVariable(c, "_serverId");
            if (!iv)
                iv = class_getInstanceVariable(c, "_messageServerId");
            if (!iv)
                continue;
            id v = object_getIvar(key, iv);
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0)
                return v;
            break;
        }
    } @catch (__unused id e) {
    }
    return nil;
}

static NSString *mgExtractKeyMutationId(id key) {
    if (!key)
        return nil;
    for (NSString *name in @[ @"_mutationId", @"_mutationID", @"_clientMutationId" ]) {
        NSString *value = mgStrIvar(key, name.UTF8String);
        if (value.length)
            return value;
    }
    return nil;
}

static NSArray<NSDictionary *> *mgPreviewMetadataForKeys(NSArray *keys,
                                                          NSDictionary<NSString *, id> *strongRefs,
                                                          NSString *owner,
                                                          NSString *thread,
                                                          MGDirectThreadContext *threadContext);

static NSMutableDictionary<NSString *, id> *mgStrongRefsForKeys(NSArray *keys, id applicator, NSString *thread) {
    NSMutableDictionary<NSString *, id> *strongRefs = [NSMutableDictionary dictionary];

    @synchronized(mgMessageRefsLock()) {
        NSMapTable *t = mgMessageRefs();
        for (id key in keys) {
            NSString *sid = mgExtractKeySid(key);
            if (!sid.length)
                continue;
            id m = [t objectForKey:sid];
            if (m)
                strongRefs[sid] = m;
        }
    }

    for (id key in keys) {
        NSString *sid = mgExtractKeySid(key);
        if (!sid.length || strongRefs[sid])
            continue;
        id m = mgFallbackLookupMessage(applicator, sid, thread);
        if (m)
            strongRefs[sid] = m;
    }

    return strongRefs;
}

// Building a preview can mean a full snapshot (deep ivar and URL walks), which
// cost several milliseconds per unsend on the main thread.
void mgDMCaptureQueuePreviewMetadataForKeys(NSArray *keys,
                                             id applicator,
                                             NSString *ownerPk,
                                             NSString *threadId,
                                             NSMutableArray<NSDictionary *> *collector) {
    if (!keys.count || !collector)
        return;
    NSArray *keysCopy = [keys copy];
    NSString *owner = ownerPk.length ? [ownerPk copy] : @"";
    NSString *thread = threadId.length ? [threadId copy] : nil;
    NSDictionary<NSString *, id> *strongRefs = mgStrongRefsForKeys(keysCopy, applicator, thread);
    MGDirectThreadContext *threadContext = MGDirectActiveThreadContext();
    dispatch_async(mgCaptureQueue(), ^{
        @autoreleasepool {
            [collector addObjectsFromArray:mgPreviewMetadataForKeys(keysCopy, strongRefs, owner, thread, threadContext)];
        }
    });
}

void mgDMCaptureAfterQueuedWork(dispatch_block_t block) {
    if (block)
        dispatch_async(mgCaptureQueue(), block);
}

static NSArray<NSDictionary *> *mgPreviewMetadataForKeys(NSArray *keys,
                                                          NSDictionary<NSString *, id> *strongRefs,
                                                          NSString *owner,
                                                          NSString *thread,
                                                          MGDirectThreadContext *threadContext) {
    NSMutableArray<NSDictionary *> *previews = [NSMutableArray arrayWithCapacity:keys.count];
    for (id key in keys) {
        NSString *sid = mgExtractKeySid(key);
        NSDictionary *snap = [MGDeletedMessagesStorage pendingCandidateSnapshotForMessageId:sid ownerPK:owner]
                                 ?: mgBuildSnapshotWithContext(strongRefs[sid], owner, threadContext);
        if (!snap)
            continue;
        NSString *senderPk = snap[@"sender_pk"];
        if (senderPk.length && [MGDeletedMessagesStorage isSenderBlocked:senderPk ownerPK:owner])
            continue;

        NSMutableDictionary *preview = [NSMutableDictionary dictionary];
        preview[@"messageId"] = sid;
        preview[@"threadId"] = snap[@"thread_id"] ?: thread ?
                                                            : @"";
        if (senderPk.length)
            preview[@"senderPk"] = senderPk;
        if ([snap[@"sender_username"] isKindOfClass:[NSString class]])
            preview[@"senderUsername"] = snap[@"sender_username"];
        if ([snap[@"sender_full_name"] isKindOfClass:[NSString class]])
            preview[@"senderFullName"] = snap[@"sender_full_name"];
        if ([snap[@"kind"] isKindOfClass:[NSNumber class]])
            preview[@"kind"] = snap[@"kind"];
        if ([snap[@"share_subtype"] isKindOfClass:[NSString class]])
            preview[@"shareSubtype"] = snap[@"share_subtype"];
        if ([snap[@"text"] isKindOfClass:[NSString class]]) {
            preview[@"text"] = snap[@"text"];
            preview[@"previewText"] = snap[@"text"];
        }
        [previews addObject:preview];
    }
    return previews;
}

static BOOL mgFinalizeSnapshot(NSDictionary *snap, NSString *sid, NSString *thread, NSString *owner) {
    if (!snap || !sid.length)
        return NO;
    NSString *senderPk = snap[@"sender_pk"];
    if (!senderPk.length)
        return NO;
    if (senderPk.length && [MGDeletedMessagesStorage isSenderBlocked:senderPk ownerPK:owner]) {
        [MGDeletedMessagesStorage removePendingCandidateForMessageId:sid ownerPK:owner];
        [MGDeletedMessagesStorage removePendingRemovalForMessageId:sid ownerPK:owner];
        return YES;
    }

    MGDeletedMessageKind kind = (MGDeletedMessageKind)[snap[@"kind"] integerValue];
    NSString *txt = snap[@"text"];
    NSString *mu = snap[@"media_url"];
    NSString *tu = snap[@"thumb_url"];
    if ((kind == MGDeletedMessageKindUnknown || kind == MGDeletedMessageKindOther) && !txt.length && !mu.length && !tu.length)
        return NO;

    NSDate *now = [NSDate date];
    MGDeletedMessage *m = [MGDeletedMessage new];
    m.messageId = sid;
    m.threadId = snap[@"thread_id"] ?: thread ?
                                              : @"";
    m.threadTitle = snap[@"thread_title"];
    m.isGroup = [snap[@"is_group"] boolValue];
    m.senderPk = senderPk ?: @"";
    m.senderUsername = snap[@"sender_username"];
    m.senderFullName = snap[@"sender_full_name"];
    m.senderProfilePicURL = snap[@"sender_profile_pic_url"];
    m.sentAt = mgDateFromSnapshotValue(snap[@"sent_at"]);
    m.capturedAt = now;
    m.deletedAt = now;
    m.kind = kind;
    m.text = txt;
    m.previewText = txt;
    m.mediaURL = mu;
    m.thumbnailURL = tu;
    m.mediaMimeType = snap[@"media_mime"];
    m.durationSeconds = [snap[@"duration"] doubleValue];
    m.viewMode = [snap[@"view_mode"] isKindOfClass:[NSNumber class]] ? [snap[@"view_mode"] integerValue] : -1;
    m.mediaURLStaleAt = mgDateFromSnapshotValue(snap[@"media_url_stale_at"]);
    id wf = snap[@"waveform"];
    if ([wf isKindOfClass:[NSArray class]])
        m.waveform = wf;
    m.replyToMessageId = snap[@"reply_to_id"];
    m.shareSubtype = snap[@"share_subtype"];
    m.shareAuthor = snap[@"share_author"];

    if (![MGDeletedMessagesStorage saveMessage:m forOwnerPK:owner])
        return NO;

    // Save the log entry before promoting media so an in-flight staged download
    // can attach itself even if it finishes while this unsend is being finalized.
    NSDictionary *latestCandidate = [MGDeletedMessagesStorage pendingCandidateSnapshotForMessageId:sid ownerPK:owner] ?: snap;
    m.mediaMimeType = latestCandidate[@"media_mime"] ?: m.mediaMimeType;
    m.mediaPath = [MGDeletedMessagesStorage promoteStagedRelativePath:latestCandidate[@"staged_media_path"]
                                                             messageId:sid
                                                               ownerPK:owner
                                                             thumbnail:NO];
    m.thumbnailPath = [MGDeletedMessagesStorage promoteStagedRelativePath:latestCandidate[@"staged_thumbnail_path"]
                                                                 messageId:sid
                                                                   ownerPK:owner
                                                                 thumbnail:YES];
    if (m.mediaPath.length || m.thumbnailPath.length) {
        [MGDeletedMessagesStorage saveMessage:m forOwnerPK:owner];
    }
    [MGDeletedMessagesStorage removePendingCandidateForMessageId:sid ownerPK:owner];
    [MGDeletedMessagesStorage removePendingRemovalForMessageId:sid ownerPK:owner];

    NSString *audioURL = snap[@"audio_url"];
    BOOL isDeeplinkOnly = (m.kind == MGDeletedMessageKindShare || m.kind == MGDeletedMessageKindLink);
    if (!m.mediaPath.length && m.kind == MGDeletedMessageKindVideo && audioURL.length && m.mediaURL.length) {
        mgDownloadAndMuxVideo(m.mediaURL, audioURL, sid, owner, NO);
    } else if (!m.mediaPath.length && !isDeeplinkOnly && m.mediaURL.length) {
        mgDownloadMedia(m.mediaURL, sid, owner, NO, m.kind, NO);
    }
    if (!m.thumbnailPath.length && m.thumbnailURL.length)
        mgDownloadMedia(m.thumbnailURL, sid, owner, YES, m.kind, NO);
    return YES;
}

static NSMutableSet<NSString *> *mgPendingFetches(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

static const NSTimeInterval kMGPendingFetchCooldown = 60;

// Guarded by mgPendingFetches().
static NSMutableDictionary<NSString *, NSDate *> *mgLastFetchAttempts(void) {
    static NSMutableDictionary<NSString *, NSDate *> *attempts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        attempts = [NSMutableDictionary dictionary];
    });
    return attempts;
}

static void mgFetchThreadForPendingRemoval(id applicator, NSString *sid, NSString *thread, NSString *owner) {
    id cache = mgDirectCacheFromApplicator(applicator);
    if (!cache || !sid.length || !thread.length || !owner.length)
        return;
    NSString *fetchKey = [NSString stringWithFormat:@"%@:%@:%@", owner, thread, sid];
    @synchronized(mgPendingFetches()) {
        if ([mgPendingFetches() containsObject:fetchKey])
            return;
        // A removal Instagram's cache can't resolve would otherwise be fetched
        // again on every sync pass.
        NSDate *last = mgLastFetchAttempts()[fetchKey];
        if (last && -last.timeIntervalSinceNow < kMGPendingFetchCooldown)
            return;
        if (mgLastFetchAttempts().count > 500)
            [mgLastFetchAttempts() removeAllObjects];
        mgLastFetchAttempts()[fetchKey] = [NSDate date];
        [mgPendingFetches() addObject:fetchKey];
    }

    void (^completion)(id) = ^(id fetchedThread) {
        @synchronized(mgPendingFetches()) {
            [mgPendingFetches() removeObject:fetchKey];
        }
        id message = mgFindMessageInFetchedThread(fetchedThread, sid, 4, [NSMutableSet set])
                         ?: mgFallbackLookupMessage(applicator, sid, thread);
        if (!message)
            return;
        NSDictionary *snap = mgBuildSnapshot(message, owner);
        if (!snap)
            return;
        dispatch_async(mgCaptureQueue(), ^{
            mgFinalizeSnapshot(snap, sid, thread, owner);
        });
    };

    SEL publicFetch = NSSelectorFromString(@"fetchThreadWithThreadId:completion:");
    SEL legacyFetch = NSSelectorFromString(@"_fetchThreadFromCacheWithThreadId:completion:");
    @try {
        if ([cache respondsToSelector:publicFetch]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(cache, publicFetch, thread, completion);
        } else if ([cache respondsToSelector:legacyFetch]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(cache, legacyFetch, thread, completion);
        } else {
            @synchronized(mgPendingFetches()) {
                [mgPendingFetches() removeObject:fetchKey];
            }
        }
    } @catch (__unused id e) {
        @synchronized(mgPendingFetches()) {
            [mgPendingFetches() removeObject:fetchKey];
        }
    }
}

void mgDMCaptureNoteRemoveKeys(NSArray *keys, id applicator,
                                NSString *ownerPk, NSString *threadId) {
    if (!mgCaptureEnabled() || !keys.count)
        return;
    NSString *owner = ownerPk.length ? [ownerPk copy] : @"";
    NSString *thread = threadId.length ? [threadId copy] : nil;

    // Resolve the real group name from IG's cache (deduped per thread).
    if (thread.length && owner.length)
        mgDMCaptureResolveThreadMeta(applicator, thread, owner);

    for (id key in keys) {
        NSString *sid = mgExtractKeySid(key);
        if (sid.length) {
            [MGDeletedMessagesStorage savePendingRemovalForMessageId:sid
                                                             threadId:thread
                                                           mutationId:mgExtractKeyMutationId(key)
                                                              ownerPK:owner];
        }
    }
    NSMutableDictionary<NSString *, id> *strongRefs = mgStrongRefsForKeys(keys, applicator, thread);
    @synchronized(mgMessageRefsLock()) {
        NSMapTable *t = mgMessageRefs();
        for (id key in keys) {
            NSString *sid = mgExtractKeySid(key);
            if (sid.length)
                [t removeObjectForKey:sid];
        }
    }

    MGDirectThreadContext *threadContext = MGDirectActiveThreadContext();
    dispatch_async(mgCaptureQueue(), ^{
        for (id key in keys) {
            NSString *sid = mgExtractKeySid(key);
            NSDictionary *snap = [MGDeletedMessagesStorage pendingCandidateSnapshotForMessageId:sid ownerPK:owner];
            if (!snap && strongRefs[sid])
                snap = mgBuildSnapshotWithContext(strongRefs[sid], owner, threadContext);
            if (snap)
                mgFinalizeSnapshot(snap, sid, thread, owner);
        }
    });
}

// Called around every sync pass, which during a backlog means hundreds of times
// in a row. A retry already queued for an owner reads the latest pending list
// when it runs, so further requests before then are dropped.
static NSMutableSet<NSString *> *mgQueuedRetryOwners(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

void mgDMCaptureRetryPendingRemovals(id applicator, NSString *ownerPk) {
    if (!mgCaptureEnabled() || !ownerPk.length)
        return;
    NSString *owner = [ownerPk copy];
    @synchronized(mgQueuedRetryOwners()) {
        if ([mgQueuedRetryOwners() containsObject:owner])
            return;
        [mgQueuedRetryOwners() addObject:owner];
    }
    MGDirectThreadContext *threadContext = MGDirectActiveThreadContext();
    dispatch_async(mgCaptureQueue(), ^{
        @synchronized(mgQueuedRetryOwners()) {
            [mgQueuedRetryOwners() removeObject:owner];
        }
        NSArray<NSDictionary *> *pending = [MGDeletedMessagesStorage pendingRemovalsForOwnerPK:owner];
        for (NSDictionary *entry in pending) {
            @autoreleasepool {
                NSString *sid = entry[@"message_id"];
                NSString *thread = entry[@"thread_id"];
                NSDictionary *snap = [MGDeletedMessagesStorage pendingCandidateSnapshotForMessageId:sid ownerPK:owner];
                if (!snap) {
                    id message = mgFallbackLookupMessage(applicator, sid, thread);
                    if (message)
                        snap = mgBuildSnapshotWithContext(message, owner, threadContext);
                }
                if (snap)
                    mgFinalizeSnapshot(snap, sid, thread, owner);
                else
                    mgFetchThreadForPendingRemoval(applicator, sid, thread, owner);
            }
        }
    });
}

#pragma mark - Group thread title resolution

static NSString *mgJoinThreadNames(NSArray<NSString *> *names) {
    if (!names.count)
        return nil;
    if (names.count <= 3)
        return [names componentsJoinedByString:@", "];
    NSArray *head = [names subarrayWithRange:NSMakeRange(0, 3)];
    return [NSString stringWithFormat:@"%@ +%lu", [head componentsJoinedByString:@", "], (unsigned long)(names.count - 3)];
}

static NSString *mgGroupCustomName(id metadata) {
    id groupMeta = mgTryObjectSelector(metadata, @"groupMetadata") ?: mgAnyIvar(metadata, "_groupMetadata");
    if (!groupMeta)
        return nil;
    NSString *name = mgTryStringSelectors(groupMeta, @[ @"customName" ]);
    if (!name.length)
        name = mgStrIvar(groupMeta, "_customName");
    return name.length ? name : nil;
}

// metadata.groupMetadata.groupPhotoIdentifier.groupImageSpecifier.remoteImageURL.url
// Only set for groups with an explicit custom photo.
static NSString *mgGroupPhotoURL(id metadata) {
    id groupMeta = mgTryObjectSelector(metadata, @"groupMetadata") ?: mgAnyIvar(metadata, "_groupMetadata");
    if (!groupMeta)
        return nil;
    id identifier = mgTryObjectSelector(groupMeta, @"groupPhotoIdentifier") ?: mgAnyIvar(groupMeta, "_groupPhotoIdentifier");
    if (!identifier)
        return nil;
    id specifier = mgTryObjectSelector(identifier, @"groupImageSpecifier") ?: mgAnyIvar(identifier, "_groupImageSpecifier");
    if (!specifier)
        return nil;
    id imageURL = mgTryObjectSelector(specifier, @"remoteImageURL") ?: mgAnyIvar(specifier, "_remoteImageURL");
    if (!imageURL)
        return nil;
    NSString *s = mgTryURLSelectors(imageURL, @[ @"url", @"fallbackURL" ]);
    return s.length ? s : nil;
}

static NSArray<NSString *> *mgThreadUserNames(id metadata) {
    id users = mgTryObjectSelector(metadata, @"users") ?: mgAnyIvar(metadata, "_users");
    if (![users isKindOfClass:[NSArray class]])
        return nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id u in (NSArray *)users) {
        NSString *n = mgTryStringSelectors(u, @[ @"fullName" ]);
        if (!n.length) {
            id fc = mgAnyIvar(u, "_fieldCache");
            if ([fc isKindOfClass:[NSDictionary class]]) {
                id v = ((NSDictionary *)fc)[@"full_name"] ?: ((NSDictionary *)fc)[@"username"];
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length])
                    n = v;
            }
        }
        if (!n.length)
            n = mgTryStringSelectors(u, @[ @"username" ]);
        if (n.length)
            [names addObject:n];
    }
    return names.count ? names : nil;
}

static id mgThreadMetadataFromObject(id threadObj) {
    if (!threadObj)
        return nil;
    Class metaCls = NSClassFromString(@"IGDirectThreadMetadata");
    id meta = mgTryObjectSelector(threadObj, @"threadMetadata") ?: mgAnyIvar(threadObj, "_threadMetadata");
    if (metaCls && [meta isKindOfClass:metaCls])
        return meta;
    id provider = mgTryObjectSelector(threadObj, @"threadInfoProvider") ?: mgAnyIvar(threadObj, "_threadInfoProvider");
    if (provider) {
        id pmeta = mgTryObjectSelector(provider, @"threadMetadata") ?: mgAnyIvar(provider, "_threadMetadata");
        if (metaCls && [pmeta isKindOfClass:metaCls])
            return pmeta;
        if (!meta)
            meta = pmeta;
    }
    if (metaCls) {
        id found = mgFindObjectWithClassNames(threadObj, @[ @"IGDirectThreadMetadata" ], 6);
        if (found)
            return found;
    }
    return meta;
}

// YES when metadata was read (group-ness known), even for a 1:1. *outTitle is
// set only for groups: the custom name, else IG-style joined participant names.
static BOOL mgExtractThreadMeta(id threadObj, BOOL *outIsGroup, NSString **outTitle, NSString **outPhotoURL) {
    id meta = mgThreadMetadataFromObject(threadObj);
    if (!meta)
        return NO;
    BOOL found = NO;
    BOOL isGroup = mgBoolSelector(meta, @"isGroup", &found);
    if (!found)
        isGroup = mgBoolIvar(meta, "_isGroup", &found);
    if (!found)
        return NO;
    NSString *title = nil;
    NSString *photo = nil;
    if (isGroup) {
        title = mgGroupCustomName(meta);
        if (!title.length)
            title = mgJoinThreadNames(mgThreadUserNames(meta));
        photo = mgGroupPhotoURL(meta);
    }
    if (outIsGroup)
        *outIsGroup = isGroup;
    if (outTitle)
        *outTitle = title;
    if (outPhotoURL)
        *outPhotoURL = photo;
    return YES;
}

static NSMutableSet<NSString *> *mgResolvedThreadMetaKeys(void) {
    static NSMutableSet<NSString *> *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSMutableSet set];
    });
    return set;
}

void mgDMCaptureResolveThreadMeta(id applicator, NSString *threadId, NSString *ownerPk) {
    if (!mgCaptureEnabled() || !threadId.length || !ownerPk.length)
        return;
    NSString *key = [NSString stringWithFormat:@"%@:%@", ownerPk, threadId];
    @synchronized(mgResolvedThreadMetaKeys()) {
        if ([mgResolvedThreadMetaKeys() containsObject:key])
            return;
        [mgResolvedThreadMetaKeys() addObject:key];
    }
    NSString *owner = [ownerPk copy];
    NSString *tid = [threadId copy];

    void (^clearKey)(void) = ^{
        @synchronized(mgResolvedThreadMetaKeys()) {
            [mgResolvedThreadMetaKeys() removeObject:key];
        }
    };
    // Returns YES once metadata was read (group or confirmed 1:1) so we stop
    // re-resolving; NO means try again on the next unsend in this thread.
    BOOL (^apply)(id) = ^BOOL(id threadObj) {
        BOOL isGroup = NO;
        NSString *title = nil;
        NSString *photo = nil;
        if (!mgExtractThreadMeta(threadObj, &isGroup, &title, &photo))
            return NO;
        if (isGroup)
            [MGDeletedMessagesStorage backfillThreadTitle:title isGroup:YES photoURL:photo forThreadId:tid ownerPK:owner];
        return YES;
    };

    id cache = mgDirectCacheFromApplicator(applicator);
    if (!cache) {
        clearKey();
        return;
    }

    // Synchronous attempt via the in-memory client state.
    @try {
        SEL sel = NSSelectorFromString(@"threadClientStateForThreadId:");
        if ([cache respondsToSelector:sel]) {
            id state = ((id (*)(id, SEL, id))objc_msgSend)(cache, sel, tid);
            if (state && apply(state))
                return;
        }
    } @catch (__unused id e) {
    }

    // Async cache fetch — the thread object carries IGDirectThreadMetadata.
    SEL publicFetch = NSSelectorFromString(@"fetchThreadWithThreadId:completion:");
    @try {
        if ([cache respondsToSelector:publicFetch]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(cache, publicFetch, tid, ^(id fetchedThread) {
                if (!apply(fetchedThread))
                    clearKey();
            });
            return;
        }
    } @catch (__unused id e) {
    }
    clearKey();
}

#pragma mark - Reaction unsend capture

static BOOL mgReactionCaptureEnabled(void) {
    return [MGUtils getBoolPref:@"msgs_deleted_log_reactions"];
}

// Resolve the message a reaction targeted, by server id. Prefers the live weak
// ref cache (populated on insert), then falls back to the thread client state.
static id mgResolveReactionTargetMessage(NSString *messageId, id applicator, NSString *threadId) {
    if (!messageId.length)
        return nil;
    id msg = nil;
    @synchronized(mgMessageRefsLock()) {
        msg = [mgMessageRefs() objectForKey:messageId];
    }
    if (!msg)
        msg = mgFallbackLookupMessage(applicator, messageId, threadId);
    return msg;
}

// Best-effort one-line preview of the message a reaction was attached to. A
// target without text yields no preview and reports its kind through `kindOut`
// instead: naming the type here would freeze the capture-time language into the
// stored record, which is then read back long after the language may have changed.
static NSString *mgReactionTargetPreview(id targetMessage, MGDeletedMessageKind *kindOut) {
    if (kindOut)
        *kindOut = MGDeletedMessageKindUnknown;
    if (!targetMessage)
        return nil;
    @try {
        NSDictionary *snap = mgBuildSnapshot(targetMessage, nil);
        NSString *txt = snap[@"text"];
        if ([txt isKindOfClass:[NSString class]] && txt.length) {
            NSString *oneLine = [txt stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            if (oneLine.length > 80)
                oneLine = [[oneLine substringToIndex:77] stringByAppendingString:@"..."];
            return oneLine;
        }
        NSNumber *kindNum = snap[@"kind"];
        if ([kindNum isKindOfClass:[NSNumber class]]) {
            MGDeletedMessageKind k = (MGDeletedMessageKind)kindNum.integerValue;
            if (k != MGDeletedMessageKindUnknown && k != MGDeletedMessageKindText) {
                if (kindOut)
                    *kindOut = k;
            }
        }
    } @catch (__unused id e) {
    }
    return nil;
}

NSDictionary *mgDMCaptureNoteReactionUnsend(id reaction,
                                             NSString *reactorPk,
                                             id targetMessage,
                                             NSString *targetMessageId,
                                             id applicator,
                                             NSString *ownerPk,
                                             NSString *threadId) {
    if (!mgReactionCaptureEnabled() || !reaction)
        return nil;

    NSString *owner = ownerPk.length ? [ownerPk copy] : @"";

    // Emoji + reactor + timestamp from IGDirectMessageReaction.
    NSString *emoji = mgStrIvar(reaction, "_userBasedReaction_emojiUnicode");
    NSString *pk = reactorPk.length ? reactorPk : mgStrIvar(reaction, "_userBasedReaction_userId");
    if (!pk.length)
        return nil;

    NSDate *reactedAt = nil;
    id ts = mgAnyIvar(reaction, "_userBasedReaction_serverTimestamp");
    if ([ts isKindOfClass:[NSDate class]])
        reactedAt = ts;

    // The "message id" of a reaction record is synthetic but stable so repeated
    // deltas dedupe: target message id + reactor + emoji.
    NSString *recordId = [NSString stringWithFormat:@"reaction:%@:%@:%@",
                                                    targetMessageId.length ? targetMessageId : @"?",
                                                    pk,
                                                    emoji.length ? emoji : @"?"];

    if (!targetMessage && targetMessageId.length) {
        targetMessage = mgResolveReactionTargetMessage(targetMessageId, applicator, threadId);
    }
    MGDeletedMessageKind targetKind = MGDeletedMessageKindUnknown;
    NSString *targetPreview = mgReactionTargetPreview(targetMessage, &targetKind);

    NSString *u = nil, *fn = nil, *pic = nil;
    mgResolveSenderInfo(pk, &u, &fn, &pic);

    BOOL threadIsGroup = NO;
    NSString *threadTitle = nil;
    if (threadId.length) {
        MGDirectThreadContext *ctx = MGDirectActiveThreadContext();
        if (ctx && [ctx.threadId isEqualToString:threadId]) {
            threadIsGroup = ctx.isGroup;
            threadTitle = ctx.threadName.length ? ctx.threadName : nil;
        }
    }

    NSDate *now = [NSDate date];
    dispatch_async(mgCaptureQueue(), ^{
        if (pk.length && [MGDeletedMessagesStorage isSenderBlocked:pk ownerPK:owner])
            return;

        MGDeletedMessage *m = [MGDeletedMessage new];
        m.messageId = recordId;
        m.threadId = threadId ?: @"";
        m.threadTitle = threadTitle;
        m.isGroup = threadIsGroup;
        m.senderPk = pk;
        m.senderUsername = u;
        m.senderFullName = fn;
        m.senderProfilePicURL = pic;
        m.sentAt = reactedAt ?: now;
        m.capturedAt = now;
        m.deletedAt = now;
        m.kind = MGDeletedMessageKindReaction;
        m.reactionEmoji = emoji;
        m.reactionTargetPreview = targetPreview;
        m.reactionTargetKind = targetKind;
        // Stored body for exports and copied text. Kept English on purpose: the
        // record outlives the language it was captured in, so the on-screen
        // sentence is rebuilt from the fields above by MGDeletedMessageDisplayBody.
        NSString *storedTarget = targetPreview.length ? targetPreview
                                                      : (targetKind != MGDeletedMessageKindUnknown
                                                             ? MGDeletedMessageKindToString(targetKind)
                                                             : nil);
        if (emoji.length && storedTarget.length) {
            m.text = [NSString stringWithFormat:@"Removed %@ from \"%@\"", emoji, storedTarget];
        } else if (emoji.length) {
            m.text = [NSString stringWithFormat:@"Removed %@ reaction", emoji];
        } else {
            m.text = @"Removed a reaction"; // MG_I18N_IGNORE: stable persisted fallback; localized at display time
        }
        m.previewText = m.text;
        m.replyToMessageId = targetMessageId;

        [MGDeletedMessagesStorage saveMessage:m forOwnerPK:owner];
    });

    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (pk.length)
        info[@"senderPk"] = pk;
    if (u.length)
        info[@"senderUsername"] = u;
    if (fn.length)
        info[@"senderFullName"] = fn;
    if (emoji.length)
        info[@"emoji"] = emoji;
    if (targetPreview.length)
        info[@"targetPreview"] = targetPreview;
    return info.copy;
}

NSString *mgDMCaptureReactionTargetPreview(NSString *messageId, id applicator, NSString *threadId) {
    id targetMessage = mgResolveReactionTargetMessage(messageId, applicator, threadId);
    MGDeletedMessageKind targetKind = MGDeletedMessageKindUnknown;
    NSString *preview = mgReactionTargetPreview(targetMessage, &targetKind);
    // This one is shown, never stored, so a text-less target can be named here.
    if (!preview.length && targetKind != MGDeletedMessageKindUnknown)
        preview = [MGDeletedMessageKindLocalizedName(targetKind) lowercaseString];
    return preview;
}
