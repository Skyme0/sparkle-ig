#if MG_DEV
// Dev-only MobileConfig probe. Records every boolean or integer read of the
// watched parameter groups with the value Instagram got, and answers chosen
// parameters with an override instead. Driven from the dev screen tour
// ("mc", "mcset <hex id> <value|clear>"); overrides apply from the next launch,
// since most gates are read once.
//
// The groups watched are the adaptive layout universes (foldables, regular
// width): their gates decide where chrome goes on a foldable, and a simulator
// that is only told it is foldable may not receive them from the server.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>

#import "../../Utils.h"
#include "../../../modules/MGSideloadFix/fishhook/fishhook.h"

static NSString *const kMGDevMCOverridesKey = @"dev_mc_overrides";

static NSMutableDictionary<NSString *, NSString *> *sMGDevMCReads;
static NSDictionary<NSString *, NSNumber *> *sMGDevMCOverrides;
static NSLock *sMGDevMCLock;

static BOOL MGDevMCWatched(unsigned long long param) {
    uint16_t group = (uint16_t)(param >> 32);
    return group == 0x0C55 || group == 0x0CFE;
}

// The type byte and flags differ between read sites for the same parameter, so
// a parameter is keyed by group, index and slot only.
static NSString *MGDevMCKey(unsigned long long param) {
    return [NSString stringWithFormat:@"%012llx", param & 0xFFFFFFFFFFFFULL];
}

static void MGDevMCRecord(unsigned long long param, long long value, BOOL overridden) {
    [sMGDevMCLock lock];
    sMGDevMCReads[MGDevMCKey(param)] = [NSString stringWithFormat:@"%016llx = %lld%@", param, value, overridden ? @" (override)" : @""];
    [sMGDevMCLock unlock];
}

static NSNumber *MGDevMCOverride(unsigned long long param) {
    return sMGDevMCOverrides[MGDevMCKey(param)];
}

static BOOL MGDevMCClassOwnsMethod(Class cls, SEL selector) {
    BOOL owns = NO;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            owns = YES;
            break;
        }
    }
    free(methods);
    return owns;
}

typedef NS_ENUM(NSInteger, MGDevMCShape) {
    MGDevMCShapePlain,
    MGDevMCShapeDefault,
    MGDevMCShapeOptions,
    MGDevMCShapeOptionsAndDefault,
};

#define MG_DEV_MC_FILTER(TYPE, CALL)                                   \
    if (!MGDevMCWatched(param))                                        \
        return CALL;                                                    \
    NSNumber *forced = MGDevMCOverride(param);                         \
    TYPE value = forced ? (TYPE)forced.longLongValue : CALL;            \
    MGDevMCRecord(param, (long long)value, forced != nil);             \
    return value;

static id MGDevMCBoolBlock(MGDevMCShape shape, SEL sel, IMP *orig) {
    switch (shape) {
    case MGDevMCShapePlain:
        return ^BOOL(id self, unsigned long long param) {
            MG_DEV_MC_FILTER(BOOL, ((BOOL (*)(id, SEL, unsigned long long))*orig)(self, sel, param))
        };
    case MGDevMCShapeDefault:
        return ^BOOL(id self, unsigned long long param, BOOL fallback) {
            MG_DEV_MC_FILTER(BOOL, ((BOOL (*)(id, SEL, unsigned long long, BOOL))*orig)(self, sel, param, fallback))
        };
    case MGDevMCShapeOptions:
        return ^BOOL(id self, unsigned long long param, id options) {
            MG_DEV_MC_FILTER(BOOL, ((BOOL (*)(id, SEL, unsigned long long, id))*orig)(self, sel, param, options))
        };
    case MGDevMCShapeOptionsAndDefault:
        return ^BOOL(id self, unsigned long long param, id options, BOOL fallback) {
            MG_DEV_MC_FILTER(BOOL, ((BOOL (*)(id, SEL, unsigned long long, id, BOOL))*orig)(self, sel, param, options, fallback))
        };
    }
    return nil;
}

static id MGDevMCIntBlock(MGDevMCShape shape, SEL sel, IMP *orig) {
    switch (shape) {
    case MGDevMCShapePlain:
        return ^long long(id self, unsigned long long param) {
            MG_DEV_MC_FILTER(long long, ((long long (*)(id, SEL, unsigned long long))*orig)(self, sel, param))
        };
    case MGDevMCShapeDefault:
        return ^long long(id self, unsigned long long param, long long fallback) {
            MG_DEV_MC_FILTER(long long, ((long long (*)(id, SEL, unsigned long long, long long))*orig)(self, sel, param, fallback))
        };
    case MGDevMCShapeOptions:
        return ^long long(id self, unsigned long long param, id options) {
            MG_DEV_MC_FILTER(long long, ((long long (*)(id, SEL, unsigned long long, id))*orig)(self, sel, param, options))
        };
    case MGDevMCShapeOptionsAndDefault:
        return ^long long(id self, unsigned long long param, id options, long long fallback) {
            MG_DEV_MC_FILTER(long long, ((long long (*)(id, SEL, unsigned long long, id, long long))*orig)(self, sel, param, options, fallback))
        };
    }
    return nil;
}

extern "C" NSString *MGDevMobileConfigProbeDump(void) {
    [sMGDevMCLock lock];
    NSArray<NSString *> *keys = [sMGDevMCReads.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *key in keys)
        [lines addObject:sMGDevMCReads[key]];
    [sMGDevMCLock unlock];
    return lines.count ? [lines componentsJoinedByString:@"\n"] : @"no reads recorded";
}

// Stored for the next launch. value nil clears the override.
extern "C" NSString *MGDevMobileConfigProbeSet(NSString *hexID, NSNumber *value) {
    unsigned long long param = strtoull(hexID.UTF8String, NULL, 16);
    if (!param)
        return @"error bad id";
    NSMutableDictionary *overrides = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kMGDevMCOverridesKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    overrides[MGDevMCKey(param)] = value;
    [NSUserDefaults.standardUserDefaults setObject:overrides forKey:kMGDevMCOverridesKey];
    return [NSString stringWithFormat:@"ok %@ = %@ (next launch)", MGDevMCKey(param), value ?: @"cleared"];
}

// Swift reads skip the Objective-C context managers and call the C cache
// getters, which the main executable imports, so they are rebound as well.
// The parameter argument position is not known for every build, so each
// argument that carries a watched group is treated as the parameter.
static BOOL (*orig_MCIGetBool)(void *, unsigned long long, unsigned long long, unsigned long long);
static BOOL hook_MCIGetBool(void *a0, unsigned long long a1, unsigned long long a2, unsigned long long a3) {
    unsigned long long param = MGDevMCWatched(a1) ? a1 : MGDevMCWatched(a2) ? a2 : MGDevMCWatched(a3) ? a3 : 0;
    if (!param)
        return orig_MCIGetBool(a0, a1, a2, a3);
    NSNumber *forced = MGDevMCOverride(param);
    BOOL value = forced ? forced.boolValue : orig_MCIGetBool(a0, a1, a2, a3);
    MGDevMCRecord(param, value, forced != nil);
    return value;
}

static long long (*orig_MCIGetInt64)(void *, unsigned long long, unsigned long long, unsigned long long);
static long long hook_MCIGetInt64(void *a0, unsigned long long a1, unsigned long long a2, unsigned long long a3) {
    unsigned long long param = MGDevMCWatched(a1) ? a1 : MGDevMCWatched(a2) ? a2 : MGDevMCWatched(a3) ? a3 : 0;
    if (!param)
        return orig_MCIGetInt64(a0, a1, a2, a3);
    NSNumber *forced = MGDevMCOverride(param);
    long long value = forced ? forced.longLongValue : orig_MCIGetInt64(a0, a1, a2, a3);
    MGDevMCRecord(param, value, forced != nil);
    return value;
}

%ctor {
    sMGDevMCLock = [[NSLock alloc] init];
    sMGDevMCReads = [NSMutableDictionary dictionary];
    sMGDevMCOverrides = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kMGDevMCOverridesKey] copy] ?: @{};

    NSArray<NSString *> *classNames = @[
        @"IGMobileConfigUserSessionContextManager", @"IGMobileConfigSessionlessContextManager", @"IGMobileConfigContextManager",
        @"FBMobileConfigUserSessionContextManager", @"FBMobileConfigSessionlessContextManager", @"FBMobileConfigContextManager",
        @"FBMobileConfigContextObjcImpl",
    ];
    struct {
        const char *selector;
        MGDevMCShape shape;
        BOOL isInt;
    } const getters[] = {
        {"getBool:", MGDevMCShapePlain, NO},
        {"getBoolWithoutLogging:", MGDevMCShapePlain, NO},
        {"getBool:withDefault:", MGDevMCShapeDefault, NO},
        {"getBoolWithoutLogging:withDefault:", MGDevMCShapeDefault, NO},
        {"getBool:withOptions:", MGDevMCShapeOptions, NO},
        {"getBool:withOptions:withDefault:", MGDevMCShapeOptionsAndDefault, NO},
        {"getInt64:", MGDevMCShapePlain, YES},
        {"getInt64WithoutLogging:", MGDevMCShapePlain, YES},
        {"getInt64:withDefault:", MGDevMCShapeDefault, YES},
        {"getInt64WithoutLogging:withDefault:", MGDevMCShapeDefault, YES},
        {"getInt64:withOptions:", MGDevMCShapeOptions, YES},
        {"getInt64:withOptions:withDefault:", MGDevMCShapeOptionsAndDefault, YES},
    };
    NSUInteger hooked = 0;
    for (NSString *className in classNames) {
        Class cls = NSClassFromString(className);
        if (!cls)
            continue;
        for (size_t i = 0; i < sizeof(getters) / sizeof(getters[0]); i++) {
            SEL sel = sel_registerName(getters[i].selector);
            if (!MGDevMCClassOwnsMethod(cls, sel))
                continue;
            IMP *orig = (IMP *)calloc(1, sizeof(IMP));
            id block = getters[i].isInt ? MGDevMCIntBlock(getters[i].shape, sel, orig) : MGDevMCBoolBlock(getters[i].shape, sel, orig);
            MSHookMessageEx(cls, sel, imp_implementationWithBlock(block), orig);
            hooked++;
        }
    }
    int rebound = rebind_symbols((struct rebinding[]){
                                     {"MCIExperimentCacheGetMobileConfigBoolean", (void *)hook_MCIGetBool, (void **)&orig_MCIGetBool},
                                     {"MCIExperimentCacheGetMobileConfigInt64", (void *)hook_MCIGetInt64, (void **)&orig_MCIGetInt64},
                                 },
                                 2);
    MGLog(@"DevMC", @"C getters rebound=%d", rebound);
    MGLog(@"DevMC", @"probe wrapped %lu getters, %lu overrides", (unsigned long)hooked, (unsigned long)sMGDevMCOverrides.count);
}
#endif
