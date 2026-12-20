//
// BlockGuard iOS - non-jailbreak dylib port of the Android block_guard project.
// Objective-C++17, arm64, iOS 15+.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <mach/mach_time.h>

#include <vector>
#include <string>
#include <unordered_map>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstdio>
#include <cstdarg>

#pragma mark - Common helpers

static inline double BGNowMs(void) {
    return CACurrentMediaTime() * 1000.0;
}

static NSString *BGTrim(NSString *s) {
    if (!s) return @"";
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *BGDocsDir(void) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    return paths.firstObject ?: NSTemporaryDirectory();
}

static NSString *BGDataDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dir = [BGDocsDir() stringByAppendingPathComponent:@"BlockGuard"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    });
    return dir;
}


#pragma mark - Config model

@interface BGRule : NSObject
@property (nonatomic, assign) NSInteger actorId;       // -1 wildcard
@property (nonatomic, assign) NSInteger actionId;
@property (nonatomic, assign) float maxDistance;
@property (nonatomic, assign) NSInteger delayMs;
@property (nonatomic, assign) NSInteger holdMs;
@property (nonatomic, assign) NSInteger counterDelayMs;
@property (nonatomic, assign) NSInteger resolveMode;
@end
@implementation BGRule
@end

@interface BGActionPoint : NSObject
@property (nonatomic, assign) CGFloat x;   // normalized 0..1
@property (nonatomic, assign) CGFloat y;
@property (nonatomic, assign) BOOL valid;
@end
@implementation BGActionPoint
@end

@interface BGBindings : NSObject
@property (nonatomic, copy) NSString *actorClass;
@property (nonatomic, copy) NSString *actorNamespace;
@property (nonatomic, copy) NSString *actorAssembly;
@property (nonatomic, copy) NSString *actorIdField;
@property (nonatomic, copy) NSString *actionField;
@property (nonatomic, copy) NSString *aliveField;
@property (nonatomic, copy) NSString *teamField;
@property (nonatomic, copy) NSString *posXField;
@property (nonatomic, copy) NSString *posYField;
@property (nonatomic, copy) NSString *posZField;
@property (nonatomic, copy) NSString *localMode;          // flag | static | first
@property (nonatomic, copy) NSString *localFlagField;
@property (nonatomic, copy) NSString *localStaticNamespace;
@property (nonatomic, copy) NSString *localStaticClass;
@property (nonatomic, copy) NSString *localStaticField;
@property (nonatomic, copy) NSString *targetField;
@property (nonatomic, strong) NSDictionary<NSString *, BGActionPoint *> *buttons;
@property (nonatomic, assign) NSInteger refreshMs;
@property (nonatomic, assign) NSInteger startupDelayMs;
@property (nonatomic, assign) BOOL onlyNearestTarget;
@property (nonatomic, assign) NSInteger maxTargets;
@property (nonatomic, assign) CGFloat coordinateScale;
@property (nonatomic, copy) NSString *tapVia;
@property (nonatomic, strong) NSArray<NSString *> *dumpFilters;

@property (nonatomic, assign) BOOL masterEnabled;
@property (nonatomic, assign) BOOL autoDefense;
@property (nonatomic, assign) BOOL autoCounter;
@property (nonatomic, assign) BOOL showOverlay;
@property (nonatomic, assign) BOOL debugLog;
@property (nonatomic, assign) BOOL logToFile;
@end
@implementation BGBindings
@end

static NSString *BGDefaultProfilesCSV(void) {
    static NSString *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSString stringWithUTF8String:R"CSV(
# actor_id,action_id,max_distance,delay_ms,hold_ms,counter_delay_ms,resolve_mode
# resolve_mode: 0=block, 1=step/evade, 2=ignore/positioning
*,101,3.5,120,500,35,1
*,102,3.5,0,700,35,1
*,103,18.0,0,1500,35,0
*,104,18.0,0,1500,35,0
*,105,30.0,1750,1500,35,1
*,206,12.0,0,700,35,0
*,201,30.0,0,80,-1,2
*,202,30.0,0,80,-1,2
*,203,30.0,0,80,-1,2
9008,101,1.5,100,120,35,1
9063,101,4.0,120,1300,35,1
)CSV"];
    });
    return s;
}

static NSString *BGDefaultConfigTxt(void) {
    return @"1 1 1 1 1 1 1 1 1 1\n"
           @"0.788557 0.824169 5.7 0 50 18 1.69\n"
           @"1 0.902091 0.782041 0.71504 0.823032 0.851214 0.582921 0.811488 0.692098 0.923539 0.51963\n"
           @"0 1 1 4 1 100\n";
}

static NSString *BGDefaultBindingsJSON(void) {
    static NSString *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSString stringWithUTF8String:R"JSON(
{
  "actor": {
    "assembly": "",
    "namespace": "",
    "class": "Actor",
    "id_field": "actorId",
    "action_field": "currentActionId",
    "alive_field": "isAlive",
    "team_field": "teamId",
    "pos_x_field": "posX",
    "pos_y_field": "posY",
    "pos_z_field": "posZ",
    "local_mode": "flag",
    "local_flag_field": "isLocal",
    "local_static_namespace": "",
    "local_static_class": "",
    "local_static_field": ""
  },
  "buttons": {
    "block": {"x": 0.105, "y": 0.79},
    "evade": {"x": 0.20, "y": 0.70},
    "normal": {"x": 0.82, "y": 0.78},
    "skill1": {"x": 0.89, "y": 0.64},
    "skill2": {"x": 0.82, "y": 0.55},
    "ex": {"x": 0.91, "y": 0.47},
    "interrupt": {"x": 0.73, "y": 0.86}
  },
  "startup_delay_ms": 12000,
  "refresh_ms": 150,
  "only_nearest_target": true,
  "max_targets": 1,
  "coordinate_scale": 1.0,
  "tap_via": "uikit",
  "dump_filters": ["Actor","Player","Battle","Fight","Skill","Role","Hero","Entity","Combat","Action","Character","Unit","State"],
  "ui": {
    "master": true,
    "auto_defense": true,
    "auto_counter": true,
    "show_overlay": true,
    "debug": false,
    "log_to_file": false
  }
}
)JSON"];
    });
    return s;
}

@interface BGConfig : NSObject
@property (nonatomic, strong) NSArray<BGRule *> *rules;
@property (nonatomic, strong) BGBindings *bindings;
@property (nonatomic, copy) NSString *dirPath;
+ (instancetype)shared;
- (BOOL)loadWithError:(NSError **)error;
- (void)reload;
- (BGRule *)ruleForActor:(NSInteger)actorId action:(NSInteger)actionId;
- (BGActionPoint *)buttonNamed:(NSString *)name;
- (void)persistUi;
@end

@implementation BGConfig
+ (instancetype)shared {
    static BGConfig *obj;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[BGConfig alloc] init]; });
    return obj;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _dirPath = BGDataDir();
        _rules = @[];
        _bindings = [[BGBindings alloc] init];
    }
    return self;
}

- (void)writeDefaultsIfNeeded {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *profilesPath = [_dirPath stringByAppendingPathComponent:@"profiles.csv"];
    NSString *configPath = [_dirPath stringByAppendingPathComponent:@"config.txt"];
    NSString *bindingsPath = [_dirPath stringByAppendingPathComponent:@"ios_bindings.json"];
    if (![fm fileExistsAtPath:profilesPath]) {
        [BGDefaultProfilesCSV() writeToFile:profilesPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if (![fm fileExistsAtPath:configPath]) {
        [BGDefaultConfigTxt() writeToFile:configPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if (![fm fileExistsAtPath:bindingsPath]) {
        [BGDefaultBindingsJSON() writeToFile:bindingsPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

- (NSArray<NSString *> *)linesOfFile:(NSString *)path {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text) return @[];
    return [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
}

- (void)parseConfigTxt:(NSString *)path into:(BGBindings *)b {
    NSArray<NSString *> *lines = [self linesOfFile:path];
    if (!lines.count) return;
    NSArray<NSString *> *parts = [[lines[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<NSNumber *> *vals = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length) [vals addObject:@(p.integerValue)];
    }
    if (vals.count >= 10) {
        b.masterEnabled   = vals[0].boolValue;
        b.autoDefense     = vals[1].boolValue;
        b.autoCounter     = vals[2].boolValue;
        b.showOverlay     = vals[5].boolValue;
        b.debugLog        = vals[6].boolValue;
        b.logToFile       = vals[7].boolValue;
    }
}

- (void)parseProfilesCSV:(NSString *)path into:(NSMutableArray<BGRule *> *)out {
    NSArray<NSString *> *lines = [self linesOfFile:path];
    for (NSString *raw in lines) {
        NSString *line = BGTrim(raw);
        if (!line.length || [line hasPrefix:@"#"]) continue;
        NSArray<NSString *> *cols = [line componentsSeparatedByString:@","];
        if (cols.count < 7) continue;
        BGRule *r = [[BGRule alloc] init];
        NSString *actor = BGTrim(cols[0]);
        r.actorId = [actor isEqualToString:@"*"] ? -1 : actor.integerValue;
        r.actionId = BGTrim(cols[1]).integerValue;
        r.maxDistance = BGTrim(cols[2]).floatValue;
        r.delayMs = BGTrim(cols[3]).integerValue;
        r.holdMs = BGTrim(cols[4]).integerValue;
        r.counterDelayMs = BGTrim(cols[5]).integerValue;
        r.resolveMode = BGTrim(cols[6]).integerValue;
        [out addObject:r];
    }
}

- (BGActionPoint *)pointFromDict:(id)obj {
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = (NSDictionary *)obj;
    BGActionPoint *p = [[BGActionPoint alloc] init];
    p.x = [d[@"x"] doubleValue];
    p.y = [d[@"y"] doubleValue];
    p.valid = (d[@"x"] != nil && d[@"y"] != nil);
    return p;
}

- (void)parseBindingsJSON:(NSString *)path into:(BGBindings *)b {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return;
    NSError *err = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (![root isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *d = (NSDictionary *)root;
    NSDictionary *actor = [d[@"actor"] isKindOfClass:[NSDictionary class]] ? d[@"actor"] : @{};
    
    b.actorAssembly = actor[@"assembly"] ?: @"";
    b.actorNamespace = actor[@"namespace"] ?: @"";
    b.actorClass = actor[@"class"] ?: @"Actor";
    b.actorIdField = actor[@"id_field"] ?: @"actorId";
    b.actionField = actor[@"action_field"] ?: @"currentActionId";
    b.aliveField = actor[@"alive_field"] ?: @"isAlive";
    b.teamField = actor[@"team_field"] ?: @"teamId";
    b.posXField = actor[@"pos_x_field"] ?: @"posX";
    b.posYField = actor[@"pos_y_field"] ?: @"posY";
    b.posZField = actor[@"pos_z_field"] ?: @"posZ";
    b.localMode = actor[@"local_mode"] ?: @"flag";
    b.localFlagField = actor[@"local_flag_field"] ?: @"isLocal";
    b.localStaticNamespace = actor[@"local_static_namespace"] ?: @"";
    b.localStaticClass = actor[@"local_static_class"] ?: @"";
    b.localStaticField = actor[@"local_static_field"] ?: @"";
    b.targetField = d[@"target_field"] ?: @"";
    
    NSMutableDictionary<NSString *, BGActionPoint *> *buttons = [NSMutableDictionary dictionary];
    NSDictionary *bd = [d[@"buttons"] isKindOfClass:[NSDictionary class]] ? d[@"buttons"] : @{};
    for (NSString *key in bd) {
        BGActionPoint *p = [self pointFromDict:bd[key]];
        if (p) buttons[key] = p;
    }
    b.buttons = buttons;
    b.startupDelayMs = d[@"startup_delay_ms"] != nil ? [d[@"startup_delay_ms"] integerValue] : 12000;
    b.refreshMs = [d[@"refresh_ms"] integerValue] ?: 150;
    b.onlyNearestTarget = d[@"only_nearest_target"] ? [d[@"only_nearest_target"] boolValue] : YES;
    b.maxTargets = [d[@"max_targets"] integerValue] ?: 1;
    b.coordinateScale = d[@"coordinate_scale"] ? [d[@"coordinate_scale"] doubleValue] : 1.0;
    b.tapVia = d[@"tap_via"] ?: @"uikit";
    b.dumpFilters = [d[@"dump_filters"] isKindOfClass:[NSArray class]] ? d[@"dump_filters"] : @[];
    
    if ([d[@"ui"] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *ui = d[@"ui"];
        if (ui[@"master"] != nil) b.masterEnabled = [ui[@"master"] boolValue];
        if (ui[@"auto_defense"] != nil) b.autoDefense = [ui[@"auto_defense"] boolValue];
        if (ui[@"auto_counter"] != nil) b.autoCounter = [ui[@"auto_counter"] boolValue];
        if (ui[@"show_overlay"] != nil) b.showOverlay = [ui[@"show_overlay"] boolValue];
        if (ui[@"debug"] != nil) b.debugLog = [ui[@"debug"] boolValue];
        if (ui[@"log_to_file"] != nil) b.logToFile = [ui[@"log_to_file"] boolValue];
    }
}

- (BOOL)loadWithError:(NSError **)error {
    [self writeDefaultsIfNeeded];
    NSString *configPath = [_dirPath stringByAppendingPathComponent:@"config.txt"];
    NSString *profilesPath = [_dirPath stringByAppendingPathComponent:@"profiles.csv"];
    NSString *bindingsPath = [_dirPath stringByAppendingPathComponent:@"ios_bindings.json"];
    
    BGBindings *b = [[BGBindings alloc] init];
    b.masterEnabled = YES;
    b.autoDefense = YES;
    b.autoCounter = YES;
    b.showOverlay = YES;
    b.debugLog = NO;
    b.logToFile = NO;
    b.refreshMs = 150;
    b.startupDelayMs = 12000;
    b.onlyNearestTarget = YES;
    b.maxTargets = 1;
    b.coordinateScale = 1.0;
    b.tapVia = @"uikit";
    b.buttons = @{};
    b.dumpFilters = @[];
    [self parseBindingsJSON:bindingsPath into:b];
    [self parseConfigTxt:configPath into:b];
    self.bindings = b;
    
    NSMutableArray<BGRule *> *rules = [NSMutableArray array];
    [self parseProfilesCSV:profilesPath into:rules];
    self.rules = rules;
    return YES;
}

- (void)reload {
    [self loadWithError:nil];
}

- (BGRule *)ruleForActor:(NSInteger)actorId action:(NSInteger)actionId {
    BGRule *wildcard = nil;
    for (BGRule *r in self.rules) {
        if (r.actionId != actionId) continue;
        if (r.actorId == actorId) return r;
        if (r.actorId == -1) wildcard = r;
    }
    return wildcard;
}

- (BGActionPoint *)buttonNamed:(NSString *)name {
    BGActionPoint *p = self.bindings.buttons[name];
    if (!p || !p.valid) return nil;
    return p;
}

- (void)persistUi {
    NSString *configPath = [_dirPath stringByAppendingPathComponent:@"config.txt"];
    NSArray<NSString *> *lines = [self linesOfFile:configPath];
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithArray:lines];
    BGBindings *b = self.bindings;
    NSString *first = [NSString stringWithFormat:@"%d %d %d 1 1 %d %d %d 0 0",
                       b.masterEnabled, b.autoDefense, b.autoCounter,
                       b.showOverlay, b.debugLog, b.logToFile];
    if (out.count) out[0] = first; else [out addObject:first];
    [[out componentsJoinedByString:@"\n"] writeToFile:configPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
@end

static void BGLog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    
    BGBindings *bindings = nil;
    if ([BGConfig.shared respondsToSelector:@selector(bindings)]) {
        bindings = BGConfig.shared.bindings;
    }
    BOOL debug = bindings ? bindings.debugLog : NO;
    BOOL toFile = bindings ? bindings.logToFile : NO;
    if (debug) NSLog(@"[BlockGuard] %@", msg);
    
    if (toFile) {
        static dispatch_queue_t q;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            q = dispatch_queue_create("bg.log", DISPATCH_QUEUE_SERIAL);
        });
        NSString *path = [BGDataDir() stringByAppendingPathComponent:@"guard.log"];
        NSString *line = [NSString stringWithFormat:@"%.3f %@\n", BGNowMs(), msg];
        dispatch_async(q, ^{
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (!fh) {
                [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
                return;
            }
            @try {
                [fh seekToEndOfFile];
                [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            } @catch (__unused NSException *e) {}
            [fh closeFile];
        });
    }
}


#pragma mark - IL2CPP bridge

struct BGIl2CppAPI {
    BOOL loaded;
    void *(*domain_get)(void);
    void **(*domain_get_assemblies)(void *, size_t *);
    void *(*assembly_get_image)(void *);
    const char *(*image_get_name)(void *);
    size_t (*image_get_class_count)(void *);
    void *(*image_get_class)(void *, size_t);
    const char *(*class_get_name)(void *);
    const char *(*class_get_namespace)(void *);
    void *(*class_get_field_from_name)(void *, const char *);
    const void *(*class_get_fields)(void *, void **);
    const char *(*field_get_name)(void *);
    size_t (*field_get_offset)(void *);
    void (*field_static_get_value)(void *, void *);
    const void *(*class_get_methods)(void *, void **);
    const char *(*method_get_name)(const void *);
    int (*method_get_param_count)(const void *);
    void *(*class_get_method_from_name)(void *, const char *, int);
    void *(*runtime_invoke)(const void *, void *, void **, void *);
    void *(*class_from_name)(const void *, const char *, const char *);
    void *(*class_get_type)(void *);
    void *(*type_get_object)(void *);
    void *(*object_get_class)(void *);
    void *(*class_get_parent)(void *);
    BOOL (*class_is_assignable_from)(void *, void *);
    size_t (*array_length)(void *);
};

static BGIl2CppAPI gIl2Cpp;

static void *BGFindSymbol(const char *name) {
    void *p = dlsym(RTLD_DEFAULT, name);
    if (p) return p;
    static std::vector<void *> handles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        uint32_t count = _dyld_image_count();
        for (uint32_t i = 0; i < count; i++) {
            const char *img = _dyld_get_image_name(i);
            if (img && strstr(img, "UnityFramework")) {
                void *h = dlopen(img, RTLD_LAZY);
                if (h) handles.push_back(h);
            }
        }
        NSString *exe = NSBundle.mainBundle.executablePath;
        if (exe.length) {
            NSString *p2 = [[exe stringByDeletingLastPathComponent]
                            stringByAppendingPathComponent:@"Frameworks/UnityFramework.framework/UnityFramework"];
            void *h2 = dlopen(p2.UTF8String, RTLD_LAZY);
            if (h2) handles.push_back(h2);
        }
    });
    for (void *h : handles) {
        p = dlsym(h, name);
        if (p) return p;
    }
    return nullptr;
}

static void BGLoadSym(void *dest, const char *name) {
    void *p = BGFindSymbol(name);
    if (p) memcpy(dest, &p, sizeof(p));
}

@interface BGIl2Cpp : NSObject
@property (nonatomic, readonly) BOOL ready;
@property (nonatomic, copy) NSString *lastError;
+ (instancetype)shared;
- (BOOL)load;
- (void *)findClassWithName:(NSString *)name namespace:(NSString *)ns assembly:(NSString *)assembly;
- (NSArray<NSValue *> *)findObjectsOfClass:(void *)klass;
- (void *)fieldOfClass:(void *)klass name:(NSString *)name;
- (NSInteger)offsetOfField:(void *)field;
- (BOOL)readStaticField:(void *)field into:(void *)buffer size:(size_t)size;
- (BOOL)safeRead:(uintptr_t)addr buffer:(void *)buffer size:(size_t)size;
- (NSString *)classNameOfObject:(void *)obj;
- (void)clearResolutionCache;
- (void)dumpToPath:(NSString *)path filters:(NSArray<NSString *> *)filters completion:(void (^)(NSUInteger classes, NSString *message))completion;
@end

@interface BGIl2Cpp () {
    NSMutableDictionary<NSString *, NSNumber *> *_classCache;
    NSMutableSet<NSString *> *_classMisses;
    NSMutableDictionary<NSString *, NSNumber *> *_fieldCache;
    NSMutableDictionary<NSString *, NSNumber *> *_methodCache;
}
- (void *)methodOfClass:(void *)klass name:(NSString *)name paramCount:(int)pc;
- (BOOL)isClass:(void *)child assignableTo:(void *)parent;
@end

@implementation BGIl2Cpp
+ (instancetype)shared {
    static BGIl2Cpp *obj;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[BGIl2Cpp alloc] init]; });
    return obj;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _classCache = [NSMutableDictionary dictionary];
        _classMisses = [NSMutableSet set];
        _fieldCache = [NSMutableDictionary dictionary];
        _methodCache = [NSMutableDictionary dictionary];
        _lastError = @"";
    }
    return self;
}

- (BOOL)ready { return gIl2Cpp.loaded; }

- (BOOL)load {
    if (gIl2Cpp.loaded) return YES;
    memset(&gIl2Cpp, 0, sizeof(gIl2Cpp));
    BGLoadSym(&gIl2Cpp.domain_get, "il2cpp_domain_get");
    BGLoadSym(&gIl2Cpp.domain_get_assemblies, "il2cpp_domain_get_assemblies");
    BGLoadSym(&gIl2Cpp.assembly_get_image, "il2cpp_assembly_get_image");
    BGLoadSym(&gIl2Cpp.image_get_name, "il2cpp_image_get_name");
    BGLoadSym(&gIl2Cpp.image_get_class_count, "il2cpp_image_get_class_count");
    BGLoadSym(&gIl2Cpp.image_get_class, "il2cpp_image_get_class");
    BGLoadSym(&gIl2Cpp.class_get_name, "il2cpp_class_get_name");
    BGLoadSym(&gIl2Cpp.class_get_namespace, "il2cpp_class_get_namespace");
    BGLoadSym(&gIl2Cpp.class_get_field_from_name, "il2cpp_class_get_field_from_name");
    BGLoadSym(&gIl2Cpp.class_get_fields, "il2cpp_class_get_fields");
    BGLoadSym(&gIl2Cpp.field_get_name, "il2cpp_field_get_name");
    BGLoadSym(&gIl2Cpp.field_get_offset, "il2cpp_field_get_offset");
    BGLoadSym(&gIl2Cpp.field_static_get_value, "il2cpp_field_static_get_value");
    BGLoadSym(&gIl2Cpp.class_get_methods, "il2cpp_class_get_methods");
    BGLoadSym(&gIl2Cpp.method_get_name, "il2cpp_method_get_name");
    BGLoadSym(&gIl2Cpp.method_get_param_count, "il2cpp_method_get_param_count");
    BGLoadSym(&gIl2Cpp.class_get_method_from_name, "il2cpp_class_get_method_from_name");
    BGLoadSym(&gIl2Cpp.runtime_invoke, "il2cpp_runtime_invoke");
    BGLoadSym(&gIl2Cpp.class_from_name, "il2cpp_class_from_name");
    BGLoadSym(&gIl2Cpp.class_get_type, "il2cpp_class_get_type");
    BGLoadSym(&gIl2Cpp.type_get_object, "il2cpp_type_get_object");
    BGLoadSym(&gIl2Cpp.object_get_class, "il2cpp_object_get_class");
    BGLoadSym(&gIl2Cpp.class_get_parent, "il2cpp_class_get_parent");
    BGLoadSym(&gIl2Cpp.class_is_assignable_from, "il2cpp_class_is_assignable_from");
    BGLoadSym(&gIl2Cpp.array_length, "il2cpp_array_length");
    
    BOOL core = gIl2Cpp.domain_get && gIl2Cpp.domain_get_assemblies &&
                gIl2Cpp.assembly_get_image && gIl2Cpp.image_get_class_count &&
                gIl2Cpp.image_get_class && gIl2Cpp.class_get_name &&
                gIl2Cpp.object_get_class;
    BOOL objects = gIl2Cpp.class_get_type && gIl2Cpp.type_get_object && gIl2Cpp.runtime_invoke;
    BOOL fields = gIl2Cpp.field_get_offset && (gIl2Cpp.class_get_field_from_name || (gIl2Cpp.class_get_fields && gIl2Cpp.field_get_name));
    gIl2Cpp.loaded = core && objects && fields;
    if (!gIl2Cpp.loaded) {
        _lastError = @"il2cpp API symbols not found";
        return NO;
    }
    _lastError = @"";
    return YES;
}

- (void *)findClassWithName:(NSString *)name namespace:(NSString *)ns assembly:(NSString *)assembly {
    if (!name.length || !gIl2Cpp.loaded) return NULL;
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@", assembly ?: @"", ns ?: @"", name];
    NSNumber *cached = _classCache[key];
    if (cached) return (void *)cached.unsignedLongLongValue;
    if ([_classMisses containsObject:key]) return NULL;
    
    void *domain = gIl2Cpp.domain_get();
    size_t count = 0;
    void **assemblies = domain ? gIl2Cpp.domain_get_assemblies(domain, &count) : NULL;
    for (size_t i = 0; assemblies && i < count; i++) {
        void *asmObj = assemblies[i];
        if (!asmObj) continue;
        void *image = gIl2Cpp.assembly_get_image(asmObj);
        if (!image) continue;
        const char *imgName = gIl2Cpp.image_get_name ? gIl2Cpp.image_get_name(image) : "";
        if (assembly.length && (!imgName || strcmp(imgName, assembly.UTF8String) != 0)) continue;
        void *klass = NULL;
        if (gIl2Cpp.class_from_name) {
            klass = gIl2Cpp.class_from_name(image, ns ? ns.UTF8String : "", name.UTF8String);
        }
        if (!klass && gIl2Cpp.image_get_class_count && gIl2Cpp.image_get_class) {
            size_t n = gIl2Cpp.image_get_class_count(image);
            for (size_t j = 0; j < n; j++) {
                void *k = gIl2Cpp.image_get_class(image, j);
                if (!k) continue;
                const char *kn = gIl2Cpp.class_get_name(k);
                const char *kns = gIl2Cpp.class_get_namespace ? gIl2Cpp.class_get_namespace(k) : "";
                if (kn && strcmp(kn, name.UTF8String) == 0 &&
                    (!ns.length || (kns && strcmp(kns, ns.UTF8String) == 0))) {
                    klass = k;
                    break;
                }
            }
        }
        if (klass) {
            _classCache[key] = @((unsigned long long)(uintptr_t)klass);
            return klass;
        }
    }
    [_classMisses addObject:key];
    return NULL;
}

- (void *)methodOfClass:(void *)klass name:(NSString *)name paramCount:(int)pc {
    if (!klass || !name.length) return NULL;
    NSString *key = [NSString stringWithFormat:@"%p|%@|%d", klass, name, pc];
    NSNumber *cached = _methodCache[key];
    if (cached) return (void *)cached.unsignedLongLongValue;
    void *found = NULL;
    if (gIl2Cpp.class_get_methods && gIl2Cpp.method_get_name && gIl2Cpp.method_get_param_count) {
        void *iter = NULL;
        const void *m = NULL;
        while ((m = gIl2Cpp.class_get_methods(klass, &iter))) {
            const char *mn = gIl2Cpp.method_get_name(m);
            if (mn && strcmp(mn, name.UTF8String) == 0 && gIl2Cpp.method_get_param_count(m) == pc) {
                found = (void *)m;
                break;
            }
        }
    }
    if (!found && gIl2Cpp.class_get_method_from_name) {
        found = gIl2Cpp.class_get_method_from_name(klass, name.UTF8String, pc);
    }
    if (found) _methodCache[key] = @((unsigned long long)(uintptr_t)found);
    return found;
}

- (NSArray<NSValue *> *)findObjectsOfClass:(void *)klass {
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    if (!klass || !gIl2Cpp.loaded) return out;
    if (!gIl2Cpp.class_get_type || !gIl2Cpp.type_get_object || !gIl2Cpp.runtime_invoke) return out;
    void *typeObj = gIl2Cpp.type_get_object(gIl2Cpp.class_get_type(klass));
    if (!typeObj) return out;
    
    void *method = NULL;
    int mode = 0;
    void *uobject = [self findClassWithName:@"Object" namespace:@"UnityEngine" assembly:@""];
    if (uobject) {
        method = [self methodOfClass:uobject name:@"FindObjectsByType" paramCount:2];
        if (method) mode = 0;
        if (!method) { method = [self methodOfClass:uobject name:@"FindObjectsOfType" paramCount:1]; if (method) mode = 1; }
        if (!method) { method = [self methodOfClass:uobject name:@"FindObjectsOfType" paramCount:2]; if (method) mode = 2; }
    }
    if (!method) {
        void *res = [self findClassWithName:@"Resources" namespace:@"UnityEngine" assembly:@""];
        if (res) {
            method = [self methodOfClass:res name:@"FindObjectsOfTypeAll" paramCount:1];
            if (method) mode = 3;
        }
    }
    if (!method) return out;
    
    void *exc = NULL;
    void *result = NULL;
    if (mode == 0) {
        int sortMode = 0;
        void *args[2] = { typeObj, &sortMode };
        result = gIl2Cpp.runtime_invoke(method, NULL, args, &exc);
    } else if (mode == 2) {
        bool includeInactive = false;
        void *args[2] = { typeObj, &includeInactive };
        result = gIl2Cpp.runtime_invoke(method, NULL, args, &exc);
    } else {
        void *args[1] = { typeObj };
        result = gIl2Cpp.runtime_invoke(method, NULL, args, &exc);
    }
    if (!result) return out;
    
    size_t len = 0;
    BOOL haveLen = NO;
    if (gIl2Cpp.array_length) {
        len = gIl2Cpp.array_length(result);
        haveLen = YES;
    }
    if (!haveLen) {
        if (![self safeRead:(uintptr_t)result + 24 buffer:&len size:sizeof(len)]) return out;
    }
    if (len > 4096) len = 4096;
    for (size_t i = 0; i < len; i++) {
        void *item = NULL;
        if (![self safeRead:(uintptr_t)result + 32 + i * 8 buffer:&item size:sizeof(item)]) continue;
        if (!item) continue;
        if (mode == 3) {
            void *actual = gIl2Cpp.object_get_class(item);
            if (![self isClass:actual assignableTo:klass]) continue;
        }
        [out addObject:[NSValue valueWithPointer:item]];
    }
    return out;
}

- (BOOL)isClass:(void *)child assignableTo:(void *)parent {
    if (!child || !parent) return NO;
    if (child == parent) return YES;
    if (gIl2Cpp.class_is_assignable_from) {
        return gIl2Cpp.class_is_assignable_from(parent, child) ? YES : NO;
    }
    void *k = child;
    for (int i = 0; i < 64 && k; i++) {
        if (k == parent) return YES;
        if (!gIl2Cpp.class_get_parent) break;
        k = gIl2Cpp.class_get_parent(k);
    }
    const char *n1 = gIl2Cpp.class_get_name ? gIl2Cpp.class_get_name(parent) : NULL;
    const char *n2 = gIl2Cpp.class_get_name ? gIl2Cpp.class_get_name(child) : NULL;
    return (n1 && n2 && strcmp(n1, n2) == 0) ? YES : NO;
}

- (void *)fieldOfClass:(void *)klass name:(NSString *)name {
    if (!klass || !name.length) return NULL;
    NSString *key = [NSString stringWithFormat:@"%p|%@", klass, name];
    NSNumber *cached = _fieldCache[key];
    if (cached) return (void *)cached.unsignedLongLongValue;
    void *field = NULL;
    if (gIl2Cpp.class_get_field_from_name) {
        field = gIl2Cpp.class_get_field_from_name(klass, name.UTF8String);
    }
    if (!field && gIl2Cpp.class_get_fields && gIl2Cpp.field_get_name) {
        void *iter = NULL;
        const void *f = NULL;
        while ((f = gIl2Cpp.class_get_fields(klass, &iter))) {
            const char *fn = gIl2Cpp.field_get_name((void *)f);
            if (fn && strcmp(fn, name.UTF8String) == 0) {
                field = (void *)f;
                break;
            }
        }
    }
    if (field) _fieldCache[key] = @((unsigned long long)(uintptr_t)field);
    return field;
}

- (NSInteger)offsetOfField:(void *)field {
    if (!field || !gIl2Cpp.field_get_offset) return -1;
    return (NSInteger)gIl2Cpp.field_get_offset(field);
}

- (BOOL)readStaticField:(void *)field into:(void *)buffer size:(size_t)size {
    if (!field || !buffer || !size || !gIl2Cpp.field_static_get_value) return NO;
    memset(buffer, 0, size);
    gIl2Cpp.field_static_get_value(field, buffer);
    return YES;
}

- (BOOL)safeRead:(uintptr_t)addr buffer:(void *)buffer size:(size_t)size {
    if (!addr || !buffer || !size) return NO;
    vm_size_t outSize = 0;
    kern_return_t kr = vm_read_overwrite(mach_task_self(),
                                         (vm_address_t)addr,
                                         (vm_size_t)size,
                                         (vm_address_t)(uintptr_t)buffer,
                                         &outSize);
    return (kr == KERN_SUCCESS && outSize == size);
}

- (void)clearResolutionCache {
    [_classCache removeAllObjects];
    [_classMisses removeAllObjects];
    [_methodCache removeAllObjects];
}

- (NSString *)classNameOfObject:(void *)obj {
    if (!obj) return @"nil";
    void *klass = NULL;
    if (![self safeRead:(uintptr_t)obj buffer:&klass size:sizeof(klass)] || !klass) return @"?";
    const char *n = gIl2Cpp.class_get_name ? gIl2Cpp.class_get_name(klass) : NULL;
    return n ? [NSString stringWithUTF8String:n] : @"?";
}

- (void)dumpToPath:(NSString *)path filters:(NSArray<NSString *> *)filters completion:(void (^)(NSUInteger, NSString *))completion {
    if (!gIl2Cpp.loaded) {
        if (completion) completion(0, @"il2cpp not loaded");
        return;
    }
    NSArray<NSString *> *filterCopy = [filters copy] ?: @[];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
        FILE *fp = fopen(path.UTF8String, "w");
        if (!fp) {
            if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(0, @"open dump file failed"); });
            return;
        }
        NSUInteger classCount = 0;
        void *domain = gIl2Cpp.domain_get();
        size_t count = 0;
        void **assemblies = domain ? gIl2Cpp.domain_get_assemblies(domain, &count) : NULL;
        fprintf(fp, "// BlockGuard il2cpp dump\n");
        for (size_t i = 0; assemblies && i < count; i++) {
            void *image = gIl2Cpp.assembly_get_image(assemblies[i]);
            if (!image) continue;
            const char *imgName = gIl2Cpp.image_get_name ? gIl2Cpp.image_get_name(image) : "?";
            size_t n = gIl2Cpp.image_get_class_count ? gIl2Cpp.image_get_class_count(image) : 0;
            fprintf(fp, "IMAGE %s classes=%zu\n", imgName ? imgName : "?", n);
        }
        for (size_t i = 0; assemblies && i < count; i++) {
            void *image = gIl2Cpp.assembly_get_image(assemblies[i]);
            if (!image) continue;
            const char *imgName = gIl2Cpp.image_get_name ? gIl2Cpp.image_get_name(image) : "?";
            size_t n = gIl2Cpp.image_get_class_count ? gIl2Cpp.image_get_class_count(image) : 0;
            for (size_t j = 0; j < n; j++) {
                void *klass = gIl2Cpp.image_get_class(image, j);
                if (!klass) continue;
                const char *kn = gIl2Cpp.class_get_name ? gIl2Cpp.class_get_name(klass) : "?";
                const char *kns = gIl2Cpp.class_get_namespace ? gIl2Cpp.class_get_namespace(klass) : "";
                NSString *full = [NSString stringWithFormat:@"%s.%s", kns ? kns : "", kn ? kn : "?"];
                BOOL match = (filterCopy.count == 0);
                for (NSString *f in filterCopy) {
                    if ([full rangeOfString:f options:NSCaseInsensitiveSearch].location != NSNotFound) {
                        match = YES;
                        break;
                    }
                }
                if (!match) continue;
                classCount++;
                fprintf(fp, "\nCLASS %s::%s  // image=%s\n", kns ? kns : "", kn ? kn : "?", imgName ? imgName : "?");
                if (gIl2Cpp.class_get_fields && gIl2Cpp.field_get_name && gIl2Cpp.field_get_offset) {
                    void *iter = NULL;
                    const void *f = NULL;
                    while ((f = gIl2Cpp.class_get_fields(klass, &iter))) {
                        const char *fn = gIl2Cpp.field_get_name((void *)f);
                        size_t off = gIl2Cpp.field_get_offset((void *)f);
                        fprintf(fp, "  FIELD %s @0x%zx\n", fn ? fn : "?", off);
                    }
                }
                if (gIl2Cpp.class_get_methods && gIl2Cpp.method_get_name && gIl2Cpp.method_get_param_count) {
                    void *iter = NULL;
                    const void *m = NULL;
                    while ((m = gIl2Cpp.class_get_methods(klass, &iter))) {
                        const char *mn = gIl2Cpp.method_get_name(m);
                        int pc = gIl2Cpp.method_get_param_count(m);
                        fprintf(fp, "  METHOD %s/%d\n", mn ? mn : "?", pc);
                    }
                }
            }
        }
        fprintf(fp, "\n// total matched classes: %lu\n", (unsigned long)classCount);
        fclose(fp);
        NSString *msg = [NSString stringWithFormat:@"dump ok: %lu classes", (unsigned long)classCount];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(classCount, msg); });
    });
}
@end

#pragma mark - Touch injection

static UIWindow *BGMainWindow(void) {
    UIApplication *app = UIApplication.sharedApplication;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        for (UIWindow *w in ws.windows) {
            if (w.windowLevel == UIWindowLevelNormal && !w.hidden && w.bounds.size.width > 0) return w;
        }
    }
    for (UIWindow *w in app.windows) {
        if (w.windowLevel == UIWindowLevelNormal && !w.hidden && w.bounds.size.width > 0) return w;
    }
    return app.windows.firstObject;
}

static UIView *BGFindViewByName(UIView *view, NSString *needle) {
    if (!view) return nil;
    NSString *cls = NSStringFromClass([view class]);
    if ([cls rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound) return view;
    for (UIView *sub in view.subviews) {
        UIView *found = BGFindViewByName(sub, needle);
        if (found) return found;
    }
    return nil;
}

static UIView *BGFindUnityView(void) {
    UIWindow *w = BGMainWindow();
    UIView *root = w.rootViewController.view;
    if (!root) return nil;
    UIView *unity = BGFindViewByName(root, @"UnityView");
    return unity ?: root;
}

typedef void *(*BGHIDClientCreateFn)(CFAllocatorRef);
typedef void *(*BGHIDCreateDigitizerFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint8_t,
                                        CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, uint8_t, uint8_t, uint8_t);
typedef void *(*BGHIDCreateFingerFn)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint8_t,
                                     CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, uint8_t, uint8_t, uint8_t);
typedef void (*BGHIDAppendFn)(void *, void *, uint32_t);
typedef void (*BGHIDDispatchFn)(void *, void *);

enum {
    BGDigitizerEventRange = 1u << 0,
    BGDigitizerEventTouch = 1u << 1,
    BGDigitizerTransducerTypeHand = 3,
};

@interface BGTouch : NSObject
@property (nonatomic, copy) NSString *preferredMode;
@property (nonatomic, readonly) NSString *modeDescription;
+ (instancetype)shared;
- (void)prepare;
- (BOOL)touchDownAt:(CGPoint)point;
- (BOOL)touchUpAt:(CGPoint)point;
- (void)cancel;
@end

@interface BGTouch () {
    BOOL _hidReady;
    void *_client;
    BGHIDClientCreateFn _clientCreate;
    BGHIDCreateDigitizerFn _createDigitizer;
    BGHIDCreateFingerFn _createFinger;
    BGHIDAppendFn _append;
    BGHIDDispatchFn _dispatch;
    id _uikitTouch;
    UIEvent *_uikitEvent;
    UIView *_uikitView;
    BOOL _down;
    CGPoint _currentPoint;
    NSString *_activeMode;
}
- (BOOL)hidSendAt:(CGPoint)p down:(BOOL)down;
- (id)makeTouchAt:(CGPoint)p view:(UIView *)view phase:(UITouchPhase)phase;
- (UIEvent *)makeEventForTouch:(id)touch;
- (BOOL)uikitSendAt:(CGPoint)p down:(BOOL)down;
@end

@implementation BGTouch
+ (instancetype)shared {
    static BGTouch *obj;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[BGTouch alloc] init]; });
    return obj;
}
- (instancetype)init {
    self = [super init];
    if (self) {
        _preferredMode = @"uikit";
        _activeMode = @"none";
    }
    return self;
}
- (NSString *)modeDescription {
    return _activeMode ?: @"none";
}

- (void)prepare {
    if (_hidReady) return;
    void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    if (!h) h = dlopen("/usr/lib/libIOKit.dylib", RTLD_LAZY);
    if (!h) return;
    _clientCreate = (BGHIDClientCreateFn)dlsym(h, "IOHIDEventSystemClientCreate");
    _createDigitizer = (BGHIDCreateDigitizerFn)dlsym(h, "IOHIDEventCreateDigitizerEvent");
    _createFinger = (BGHIDCreateFingerFn)dlsym(h, "IOHIDEventCreateDigitizerFingerEvent");
    _append = (BGHIDAppendFn)dlsym(h, "IOHIDEventAppendEvent");
    _dispatch = (BGHIDDispatchFn)dlsym(h, "IOHIDEventSystemClientDispatchEvent");
    if (_clientCreate && _createDigitizer && _createFinger && _append && _dispatch) {
        _hidReady = YES;
    }
}

- (BOOL)hidSendAt:(CGPoint)p down:(BOOL)down {
    if (!_hidReady) return NO;
    if (!_client) _client = _clientCreate(kCFAllocatorDefault);
    if (!_client) return NO;
    uint64_t ts = mach_absolute_time();
    uint32_t mask = down ? (BGDigitizerEventTouch | BGDigitizerEventRange) : BGDigitizerEventTouch;
    uint8_t range = down ? 1 : 0;
    uint8_t touch = down ? 1 : 0;
    void *hand = _createDigitizer(kCFAllocatorDefault, ts, BGDigitizerTransducerTypeHand, 0, 0, mask, 0,
                                  p.x, p.y, 0, 0, 0, range, touch, 0);
    if (!hand) return NO;
    void *finger = _createFinger(kCFAllocatorDefault, ts, 1, 2, mask, 0,
                                 p.x, p.y, 0, 0, 0, range, touch, 0);
    if (finger) {
        _append(hand, finger, 0);
        CFRelease((CFTypeRef)finger);
    }
    _dispatch(_client, hand);
    CFRelease((CFTypeRef)hand);
    _activeMode = @"hid";
    return YES;
}

- (id)makeTouchAt:(CGPoint)p view:(UIView *)view phase:(UITouchPhase)phase {
    Class touchCls = NSClassFromString(@"UITouch");
    if (!touchCls) return nil;
    id touch = [[touchCls alloc] init];
    if (!touch) return nil;
    SEL s = NSSelectorFromString(@"_setLocationInWindow:resetPrevious:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, s, p, YES);
    }
    s = NSSelectorFromString(@"_setPhase:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, s, phase);
    }
    s = NSSelectorFromString(@"_setTapCount:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(touch, s, 1);
    }
    s = NSSelectorFromString(@"_setTimestamp:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, s, [[NSProcessInfo processInfo] systemUptime]);
    }
    s = NSSelectorFromString(@"_setView:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, id))objc_msgSend)(touch, s, view);
    }
    s = NSSelectorFromString(@"_setWindow:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, id))objc_msgSend)(touch, s, view.window);
    }
    s = NSSelectorFromString(@"_setIsFirstTouchForView:");
    if ([touch respondsToSelector:s]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, s, YES);
    }
    return touch;
}

- (UIEvent *)makeEventForTouch:(id)touch {
    UIApplication *app = UIApplication.sharedApplication;
    SEL sel = NSSelectorFromString(@"_touchesEvent");
    UIEvent *ev = nil;
    if ([app respondsToSelector:sel]) {
        ev = ((id (*)(id, SEL))objc_msgSend)(app, sel);
    }
    if (!ev) ev = [[UIEvent alloc] init];
    SEL add = NSSelectorFromString(@"_addTouch:forDelayedDelivery:");
    if ([ev respondsToSelector:add]) {
        ((void (*)(id, SEL, id, BOOL))objc_msgSend)(ev, add, touch, NO);
    }
    return ev;
}

- (BOOL)uikitSendAt:(CGPoint)p down:(BOOL)down {
    UIView *view = _uikitView ?: (_uikitView = BGFindUnityView());
    if (!view) return NO;
    @try {
        if (down) {
            id touch = [self makeTouchAt:p view:view phase:UITouchPhaseBegan];
            if (!touch) return NO;
            UIEvent *ev = [self makeEventForTouch:touch];
            _uikitTouch = touch;
            _uikitEvent = ev;
            NSSet *set = [NSSet setWithObject:touch];
            [view touchesBegan:set withEvent:ev];
        } else {
            id touch = _uikitTouch;
            if (!touch) return NO;
            SEL s = NSSelectorFromString(@"_setLocationInWindow:resetPrevious:");
            if ([touch respondsToSelector:s]) {
                ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, s, p, YES);
            }
            s = NSSelectorFromString(@"_setPhase:");
            if ([touch respondsToSelector:s]) {
                ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, s, UITouchPhaseEnded);
            }
            NSSet *set = [NSSet setWithObject:touch];
            [_uikitView touchesEnded:set withEvent:_uikitEvent];
            _uikitTouch = nil;
            _uikitEvent = nil;
        }
        _activeMode = @"uikit";
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

- (BOOL)touchDownAt:(CGPoint)point {
    if (_down) return YES;
    [self prepare];
    NSString *mode = self.preferredMode ?: @"uikit";
    BOOL ok = NO;
    if ([mode isEqualToString:@"hid"]) {
        ok = [self hidSendAt:point down:YES];
    } else if ([mode isEqualToString:@"none"]) {
        ok = NO;
    } else if ([mode isEqualToString:@"auto"]) {
        ok = [self uikitSendAt:point down:YES];
        if (!ok) ok = [self hidSendAt:point down:YES];
    } else {
        ok = [self uikitSendAt:point down:YES];
        if (!ok) ok = [self hidSendAt:point down:YES];
    }
    if (ok) {
        _down = YES;
        _currentPoint = point;
    }
    return ok;
}

- (BOOL)touchUpAt:(CGPoint)point {
    if (!_down) return YES;
    [self prepare];
    NSString *mode = self.preferredMode ?: @"uikit";
    BOOL ok = NO;
    if ([mode isEqualToString:@"hid"]) {
        ok = [self hidSendAt:point down:NO];
    } else if ([mode isEqualToString:@"none"]) {
        ok = YES;
    } else if ([mode isEqualToString:@"auto"]) {
        ok = [self uikitSendAt:point down:NO];
        if (!ok) ok = [self hidSendAt:point down:NO];
    } else {
        ok = [self uikitSendAt:point down:NO];
        if (!ok) ok = [self hidSendAt:point down:NO];
    }
    _down = NO;
    return ok;
}

- (void)cancel {
    if (_down) {
        [self touchUpAt:_currentPoint];
    }
}
@end

#pragma mark - Game engine

struct BGRuleSnapshot {
    NSInteger actionId = 0;
    float maxDistance = 0;
    NSInteger delayMs = 0;
    NSInteger holdMs = 0;
    NSInteger counterDelayMs = -1;
    NSInteger resolveMode = 0;
    BOOL valid = NO;
};

static BGRuleSnapshot BGSnapshotFromRule(BGRule *r) {
    BGRuleSnapshot s;
    if (!r) return s;
    s.actionId = r.actionId;
    s.maxDistance = r.maxDistance;
    s.delayMs = r.delayMs;
    s.holdMs = r.holdMs;
    s.counterDelayMs = r.counterDelayMs;
    s.resolveMode = r.resolveMode;
    s.valid = YES;
    return s;
}

struct BGActorInfo {
    void *obj = nullptr;
    int32_t actorId = 0;
    int32_t actionId = 0;
    int32_t team = 0;
    BOOL alive = YES;
    BOOL isLocal = NO;
    BOOL hasPos = NO;
    float x = 0, y = 0, z = 0;
    double dist = 0;
};

struct BGState {
    NSInteger lastAction = 0;
    BOOL armed = NO;
    BOOL pressed = NO;
    double tapAt = 0;
    double releaseAt = 0;
    BGRuleSnapshot rule;
    BGRuleSnapshot counterRule;
    BOOL counterPending = NO;
    BOOL counterScheduled = NO;
    BOOL counterPressed = NO;
    double counterAt = 0;
    double counterReleaseAt = 0;
};

static void BGInstallOverlay(void);

@interface BGGame : NSObject
@property (nonatomic, assign) BOOL masterEnabled;
@property (nonatomic, assign) BOOL autoDefense;
@property (nonatomic, assign) BOOL autoCounter;
@property (nonatomic, assign) BOOL debug;
@property (nonatomic, readonly) NSString *statusText;
@property (nonatomic, readonly) NSString *logText;
+ (instancetype)shared;
- (void)start;
- (void)reloadConfig;
- (void)applyConfig;
- (void)dumpIl2CppWithCompletion:(void (^)(NSString *message))completion;
- (void)testTap;
- (void)resetTaps;
@end

@interface BGGame () {
    CADisplayLink *_link;
    BGIl2Cpp *_api;
    BGTouch *_touch;
    BGConfig *_config;
    BOOL _started;
    void *_actorClass;
    void *_localStaticClass;
    void *_localStaticField;
    NSInteger _offId, _offAction, _offAlive, _offTeam, _offX, _offY, _offZ, _offLocal;
    BOOL _bindingsResolved;
    BOOL _hasPos;
    std::vector<void *> _actorObjs;
    std::unordered_map<void *, BGState> _states;
    double _lastScanMs;
    double _lastStatusMs;
    double _lastBindAttemptMs;
    double _startedAtMs;
    BOOL _missingLogged;
    BOOL _touchActive;
    void *_touchActor;
    BOOL _touchIsCounter;
    double _touchReleaseAt;
    CGPoint _touchPoint;
    NSString *_status;
    NSString *_lastEvent;
    NSString *_log;
}
- (void)resolveBindingsIfNeeded;
- (void)scanActorsIfNeeded:(double)now;
- (CGPoint)screenPointForNormalized:(BGActionPoint *)bp;
- (BGActionPoint *)buttonForMode:(NSInteger)mode;
- (BOOL)pressForRule:(BGRuleSnapshot)rule actor:(void *)actor isCounter:(BOOL)isCounter now:(double)now;
- (BOOL)isAliveObject:(void *)obj;
- (void)updateStatusWithActors:(int)actors local:(BOOL)local targetAction:(int)action dist:(float)dist now:(double)now;
- (void)installOverlayIfNeeded;
@end

@implementation BGGame
+ (instancetype)shared {
    static BGGame *obj;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ obj = [[BGGame alloc] init]; });
    return obj;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _api = BGIl2Cpp.shared;
        _touch = BGTouch.shared;
        _config = BGConfig.shared;
        _actorClass = NULL;
        _localStaticClass = NULL;
        _localStaticField = NULL;
        _offId = _offAction = _offAlive = _offTeam = -1;
        _offX = _offY = _offZ = _offLocal = -1;
        _lastBindAttemptMs = 0;
        _missingLogged = NO;
        _status = @"booting";
        _lastEvent = @"";
        _log = @"";
        _touchActive = NO;
    }
    return self;
}

- (NSString *)statusText { return _status; }
- (NSString *)logText { return _log; }

- (void)appendEvent:(NSString *)ev {
    _lastEvent = ev;
    _log = [NSString stringWithFormat:@"%.3f %@\n%@", BGNowMs(), ev, _log ?: @""];
    if (_log.length > 4000) _log = [_log substringToIndex:4000];
    BGLog(@"%@", ev);
}

- (void)applyConfig {
    BGBindings *b = _config.bindings;
    self.masterEnabled = b.masterEnabled;
    self.autoDefense = b.autoDefense;
    self.autoCounter = b.autoCounter;
    self.debug = b.debugLog;
    _touch.preferredMode = b.tapVia ?: @"uikit";
}

- (void)start {
    if (_started) return;
    _started = YES;
    _startedAtMs = BGNowMs();
    [_config loadWithError:nil];
    [self applyConfig];
    [_api load];
    [_touch prepare];
    if (!_api.ready) {
        [self appendEvent:[NSString stringWithFormat:@"il2cpp load failed: %@", _api.lastError]];
    } else {
        [self appendEvent:@"il2cpp API ready"];
    }
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(onFrame)];
    _link.preferredFramesPerSecond = 60;
    [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    [self installOverlayIfNeeded];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self installOverlayIfNeeded];
    });
}

- (void)reloadConfig {
    [_config reload];
    [self applyConfig];
    _bindingsResolved = NO;
    _actorClass = NULL;
    _localStaticClass = NULL;
    _localStaticField = NULL;
    _states.clear();
    _lastScanMs = 0;
    _lastBindAttemptMs = 0;
    _missingLogged = NO;
    [self appendEvent:@"config reloaded"];
}

- (void)resetTaps {
    if (_touchActive) {
        [_touch touchUpAt:_touchPoint];
    }
    _touchActive = NO;
    _touchActor = NULL;
    _touchIsCounter = NO;
    for (auto &kv : _states) {
        kv.second.armed = NO;
        kv.second.pressed = NO;
        kv.second.counterScheduled = NO;
        kv.second.counterPressed = NO;
        kv.second.counterPending = NO;
    }
}

- (void)resolveBindingsIfNeeded {
    if (_bindingsResolved) return;
    double now = BGNowMs();
    if (now - _lastBindAttemptMs < 1000.0) return;
    _lastBindAttemptMs = now;
    BGBindings *b = _config.bindings;
    if (!_api.ready) [_api load];
    if (!_api.ready) return;
    [_api clearResolutionCache];
    _actorClass = [_api findClassWithName:b.actorClass namespace:b.actorNamespace assembly:b.actorAssembly];
    if (!_actorClass) {
        if (!_missingLogged) {
            [self appendEvent:[NSString stringWithFormat:@"class not found: %@.%@ (will retry)", b.actorNamespace, b.actorClass]];
            _missingLogged = YES;
        }
        return;
    }
    _bindingsResolved = YES;
    _missingLogged = NO;
    _offId = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.actorIdField]];
    _offAction = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.actionField]];
    _offAlive = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.aliveField]];
    _offTeam = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.teamField]];
    _offX = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.posXField]];
    _offY = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.posYField]];
    _offZ = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.posZField]];
    _offLocal = [_api offsetOfField:[_api fieldOfClass:_actorClass name:b.localFlagField]];
    _hasPos = (_offX >= 0 && _offY >= 0 && _offZ >= 0);
    
    if ([b.localMode isEqualToString:@"static"]) {
        _localStaticClass = [_api findClassWithName:b.localStaticClass namespace:b.localStaticNamespace assembly:@""];
        if (_localStaticClass) {
            _localStaticField = [_api fieldOfClass:_localStaticClass name:b.localStaticField];
        }
    }
    [self appendEvent:[NSString stringWithFormat:@"bind %@.%@ id=%ld act=%ld pos=%d local=%ld",
                       b.actorNamespace, b.actorClass, (long)_offId, (long)_offAction, _hasPos, (long)_offLocal]];
}

static inline BOOL BGReadInt(BGIl2Cpp *api, void *obj, NSInteger off, int32_t *out) {
    if (!obj || off < 0) return NO;
    return [api safeRead:(uintptr_t)obj + (uintptr_t)off buffer:out size:sizeof(*out)];
}
static inline BOOL BGReadFloat(BGIl2Cpp *api, void *obj, NSInteger off, float *out) {
    if (!obj || off < 0) return NO;
    return [api safeRead:(uintptr_t)obj + (uintptr_t)off buffer:out size:sizeof(*out)];
}
static inline BOOL BGReadBool(BGIl2Cpp *api, void *obj, NSInteger off, BOOL *out) {
    if (!obj || off < 0) return NO;
    uint8_t v = 0;
    if (![api safeRead:(uintptr_t)obj + (uintptr_t)off buffer:&v size:1]) return NO;
    *out = v ? YES : NO;
    return YES;
}

- (void)scanActorsIfNeeded:(double)now {
    [self resolveBindingsIfNeeded];
    if (!_actorClass) return;
    NSInteger refresh = MAX(50, _config.bindings.refreshMs);
    if (now - _lastScanMs < refresh) return;
    _lastScanMs = now;
    NSArray<NSValue *> *arr = [_api findObjectsOfClass:_actorClass];
    _actorObjs.clear();
    for (NSValue *v in arr) {
        if (v.pointerValue) _actorObjs.push_back(v.pointerValue);
    }
    if (_actorObjs.size() > 512) _actorObjs.resize(512);
}

- (CGPoint)screenPointForNormalized:(BGActionPoint *)bp {
    UIWindow *w = BGMainWindow();
    CGSize size = w ? w.bounds.size : UIScreen.mainScreen.bounds.size;
    if (size.width <= 1 || size.height <= 1) return CGPointZero;
    CGFloat scale = _config.bindings.coordinateScale > 0 ? _config.bindings.coordinateScale : 1.0;
    CGFloat nx = MIN(MAX(bp.x, 0), 1);
    CGFloat ny = MIN(MAX(bp.y, 0), 1);
    return CGPointMake(nx * size.width * scale, ny * size.height * scale);
}

- (BGActionPoint *)buttonForMode:(NSInteger)mode {
    NSString *name = (mode == 1) ? @"evade" : @"block";
    return [_config buttonNamed:name];
}

- (BOOL)pressForRule:(BGRuleSnapshot)rule actor:(void *)actor isCounter:(BOOL)isCounter now:(double)now {
    if (_touchActive) return NO;
    BGActionPoint *bp = [self buttonForMode:rule.resolveMode];
    if (!bp) {
        [self appendEvent:[NSString stringWithFormat:@"missing button for resolve_mode=%ld", (long)rule.resolveMode]];
        return NO;
    }
    CGPoint pt = [self screenPointForNormalized:bp];
    if (![_touch touchDownAt:pt]) {
        [self appendEvent:[NSString stringWithFormat:@"touch down failed (%@)", _touch.modeDescription]];
        return NO;
    }
    _touchActive = YES;
    _touchActor = actor;
    _touchIsCounter = isCounter;
    _touchPoint = pt;
    NSInteger hold = isCounter ? MIN(rule.holdMs, 120) : rule.holdMs;
    if (hold < 30) hold = 30;
    _touchReleaseAt = now + hold;
    [self appendEvent:[NSString stringWithFormat:@"%s act=%ld mode=%ld hold=%ld",
                       isCounter ? "counter" : "defend", (long)rule.actionId, (long)rule.resolveMode, (long)hold]];
    return YES;
}

- (void)onFrame {
    if (!_started) return;
    double now = BGNowMs();
    if (!self.masterEnabled) {
        if (_touchActive && now >= _touchReleaseAt) {
            [_touch touchUpAt:_touchPoint];
            _touchActive = NO;
            _touchActor = NULL;
            _touchIsCounter = NO;
        }
        [self updateStatusWithActors:0 local:NO targetAction:0 dist:0 now:now];
        return;
    }
    if (!self.autoDefense) {
        [self updateStatusWithActors:(int)_actorObjs.size() local:NO targetAction:0 dist:0 now:now];
        return;
    }
    if (now - _startedAtMs < _config.bindings.startupDelayMs) {
        [self updateStatusWithActors:0 local:NO targetAction:0 dist:0 now:now];
        return;
    }
    [self scanActorsIfNeeded:now];
    
    if (_touchActive && now >= _touchReleaseAt) {
        [_touch touchUpAt:_touchPoint];
        _touchActive = NO;
        void *actor = _touchActor;
        BOOL wasCounter = _touchIsCounter;
        _touchActor = NULL;
        _touchIsCounter = NO;
        auto it = _states.find(actor);
        if (it != _states.end()) {
            BGState &st = it->second;
            if (wasCounter) {
                st.counterPressed = NO;
                st.counterScheduled = NO;
                st.armed = NO;
                st.rule.valid = NO;
            } else {
                st.pressed = NO;
                if (st.rule.valid && st.rule.counterDelayMs >= 0 && _config.bindings.autoCounter) {
                    st.counterPending = YES;
                    st.counterRule = st.rule;
                } else {
                    st.counterPending = NO;
                }
                st.rule.valid = NO;
            }
        }
    }
    
    if (!_actorClass) {
        [self updateStatusWithActors:0 local:NO targetAction:0 dist:0 now:now];
        return;
    }
    BGBindings *b = _config.bindings;
    std::vector<BGActorInfo> actors;
    actors.reserve(_actorObjs.size());
    for (void *obj : _actorObjs) {
        BGActorInfo a;
        a.obj = obj;
        int32_t v = 0;
        if ([self isAliveObject:obj]) {
            if (BGReadInt(_api, obj, _offId, &v)) a.actorId = v;
            if (BGReadInt(_api, obj, _offAction, &v)) a.actionId = v;
            if (BGReadInt(_api, obj, _offTeam, &v)) a.team = v;
            BOOL bv = YES;
            if (BGReadBool(_api, obj, _offAlive, &bv)) a.alive = bv;
            BOOL lv = NO;
            if (BGReadBool(_api, obj, _offLocal, &lv)) a.isLocal = lv;
            if (_hasPos) {
                float x=0,y=0,z=0;
                if (BGReadFloat(_api, obj, _offX, &x) && BGReadFloat(_api, obj, _offY, &y) && BGReadFloat(_api, obj, _offZ, &z)) {
                    a.hasPos = YES; a.x = x; a.y = y; a.z = z;
                }
            }
            actors.push_back(a);
        }
    }
    if (actors.empty()) {
        [self updateStatusWithActors:0 local:NO targetAction:0 dist:0 now:now];
        return;
    }
    
    void *localPtr = NULL;
    if ([b.localMode isEqualToString:@"static"] && _localStaticField) {
        void *ptr = NULL;
        if ([_api readStaticField:_localStaticField into:&ptr size:sizeof(ptr)]) localPtr = ptr;
    }
    BGActorInfo *local = nullptr;
    if (localPtr) {
        for (auto &a : actors) if (a.obj == localPtr) { local = &a; break; }
    }
    if (!local) {
        for (auto &a : actors) if (a.isLocal) { local = &a; break; }
    }
    if (!local && [b.localMode isEqualToString:@"first"]) local = &actors[0];
    if (!local) {
        [self updateStatusWithActors:(int)actors.size() local:NO targetAction:0 dist:0 now:now];
        return;
    }
    
    std::vector<BGActorInfo *> candidates;
    for (auto &a : actors) {
        if (a.obj == local->obj) continue;
        if (!a.alive) continue;
        if (_offTeam >= 0 && a.team == local->team) continue;
        if (a.hasPos && local->hasPos) {
            float dx = a.x - local->x, dy = a.y - local->y, dz = a.z - local->z;
            a.dist = sqrt((double)(dx*dx + dy*dy + dz*dz));
        } else {
            a.dist = 0;
        }
        candidates.push_back(&a);
    }
    std::sort(candidates.begin(), candidates.end(), [](const BGActorInfo *a, const BGActorInfo *b) {
        return a->dist < b->dist;
    });
    int maxTargets = (int)MAX(1, b.maxTargets);
    if (b.onlyNearestTarget) maxTargets = 1;
    int processed = 0;
    int shownAction = 0;
    float shownDist = 0;
    for (BGActorInfo *ap : candidates) {
        if (processed >= maxTargets) break;
        BGActorInfo &a = *ap;
        BGRule *rule = [_config ruleForActor:a.actorId action:a.actionId];
        BGState &st = _states[a.obj];
        if (rule && rule.resolveMode != 2) {
            if (_hasPos && local->hasPos && a.dist > rule.maxDistance) {
                rule = nil;
            }
        } else {
            rule = nil;
        }
        // Detect action change.
        if (st.lastAction != a.actionId) {
            if (st.counterPending && a.actionId != 0 && _config.bindings.autoCounter && st.counterRule.valid) {
                st.counterScheduled = YES;
                st.counterAt = now + MAX(0, st.counterRule.counterDelayMs);
                st.counterPressed = NO;
                st.counterPending = NO;
                st.rule = st.counterRule;
                st.armed = NO;
                [self appendEvent:[NSString stringWithFormat:@"counter arm act=%d delay=%ld", a.actionId, (long)st.counterRule.counterDelayMs]];
            } else if (a.actionId == 0) {
                st.counterPending = NO;
                st.counterScheduled = NO;
                st.counterPressed = NO;
                st.armed = NO;
                st.rule.valid = NO;
            }
            st.lastAction = a.actionId;
            if (rule && !st.counterScheduled) {
                st.rule = BGSnapshotFromRule(rule);
                st.armed = YES;
                st.tapAt = now + MAX(0, rule.delayMs);
                st.releaseAt = st.tapAt + MAX(0, rule.holdMs);
                st.pressed = NO;
            } else if (!st.counterScheduled) {
                st.armed = NO;
                st.rule.valid = NO;
            }
        }
        // Trigger counter tap.
        if (st.counterScheduled && !st.counterPressed && !_touchActive && now >= st.counterAt) {
            if ([self pressForRule:st.rule actor:a.obj isCounter:YES now:now]) {
                st.counterPressed = YES;
                st.counterReleaseAt = _touchReleaseAt;
            }
            continue;
        }
        // Trigger normal defense tap.
        if (st.armed && !st.pressed && !_touchActive && now >= st.tapAt) {
            if ([self pressForRule:st.rule actor:a.obj isCounter:NO now:now]) {
                st.pressed = YES;
            }
        }
        shownAction = a.actionId;
        shownDist = (float)a.dist;
        processed++;
    }
    [self updateStatusWithActors:(int)actors.size() local:YES targetAction:shownAction dist:shownDist now:now];
}

- (BOOL)isAliveObject:(void *)obj {
    void *klass = NULL;
    return [_api safeRead:(uintptr_t)obj buffer:&klass size:sizeof(klass)] && klass != NULL;
}

- (void)updateStatusWithActors:(int)actors local:(BOOL)local targetAction:(int)action dist:(float)dist now:(double)now {
    if (now - _lastStatusMs < 100) return;
    _lastStatusMs = now;
    _status = [NSString stringWithFormat:@"il2cpp:%@  touch:%@\nclass:%@  actors:%d  local:%@\nrules:%lu  targetAct:%d  dist:%.2f\n%@",
               _api.ready ? @"ok" : @"fail", _touch.modeDescription,
               _config.bindings.actorClass ?: @"?", actors, local ? @"yes" : @"no",
               (unsigned long)_config.rules.count, action, dist, _lastEvent ?: @""];
}

- (void)dumpIl2CppWithCompletion:(void (^)(NSString *message))completion {
    NSString *path = [BGDataDir() stringByAppendingPathComponent:@"il2cpp_dump.txt"];
    [_api dumpToPath:path filters:_config.bindings.dumpFilters completion:^(NSUInteger count, NSString *message) {
        [self appendEvent:message];
        if (completion) completion([NSString stringWithFormat:@"%@\n%@", message, path]);
    }];
}

- (void)testTap {
    BGActionPoint *bp = [_config buttonNamed:@"block"] ?: [_config buttonNamed:@"evade"];
    if (!bp) { [self appendEvent:@"no button configured"]; return; }
    CGPoint pt = [self screenPointForNormalized:bp];
    if ([_touch touchDownAt:pt]) {
        [self appendEvent:[NSString stringWithFormat:@"test tap %.0f,%.0f via %@", pt.x, pt.y, _touch.modeDescription]];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self->_touch touchUpAt:pt];
        });
    } else {
        [self appendEvent:[NSString stringWithFormat:@"test tap failed via %@", _touch.modeDescription]];
    }
}

- (void)installOverlayIfNeeded {
    if (!_config.bindings.showOverlay) return;
    BGInstallOverlay();
}
@end

#pragma mark - Overlay UI

@interface BGPassthroughView : UIView
@end
@implementation BGPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

@interface BGOverlayController : UIViewController
@property (nonatomic, strong) UIButton *handle;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UISwitch *swMaster;
@property (nonatomic, strong) UISwitch *swDefense;
@property (nonatomic, strong) UISwitch *swCounter;
@property (nonatomic, strong) UISwitch *swDebug;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSTimer *timer;
@end

@implementation BGOverlayController
- (void)loadView {
    BGPassthroughView *root = [[BGPassthroughView alloc] initWithFrame:UIScreen.mainScreen.bounds];
    root.backgroundColor = [UIColor clearColor];
    self.view = root;
}

- (UILabel *)makeLabel:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = font;
    l.textColor = color;
    l.numberOfLines = 0;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

- (UIView *)makeRow:(NSString *)title control:(UIView *)control {
    UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
    UILabel *l = [self makeLabel:title font:[UIFont systemFontOfSize:13 weight:UIFontWeightMedium] color:[UIColor whiteColor]];
    l.frame = CGRectMake(10, 6, 200, 28);
    control.frame = CGRectMake(220, 5, 60, 30);
    [row addSubview:l];
    [row addSubview:control];
    return row;
}

- (UIButton *)makeButton:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    b.layer.cornerRadius = 8;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    BGGame *game = BGGame.shared;
    
    self.handle = [UIButton buttonWithType:UIButtonTypeCustom];
    self.handle.frame = CGRectMake(8, 64, 46, 46);
    [self.handle setTitle:@"BG" forState:UIControlStateNormal];
    [self.handle setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.handle.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    self.handle.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.08 alpha:0.9];
    self.handle.layer.cornerRadius = 23;
    self.handle.layer.borderWidth = 1;
    self.handle.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
    [self.handle addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onHandlePan:)];
    [self.handle addGestureRecognizer:pan];
    [self.view addSubview:self.handle];
    
    self.panel = [[UIView alloc] initWithFrame:CGRectZero];
    self.panel.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.92];
    self.panel.layer.cornerRadius = 12;
    self.panel.layer.borderWidth = 1;
    self.panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
    [self.view addSubview:self.panel];
    
    CGFloat y = 10;
    UILabel *title = [self makeLabel:@"BlockGuard iOS" font:[UIFont boldSystemFontOfSize:16] color:[UIColor whiteColor]];
    title.frame = CGRectMake(10, y, 280, 24);
    [self.panel addSubview:title];
    y += 30;
    
    self.swMaster = [[UISwitch alloc] init];
    self.swMaster.on = game.masterEnabled;
    [self.swMaster addTarget:self action:@selector(onSwitchChanged) forControlEvents:UIControlEventValueChanged];
    UIView *row1 = [self makeRow:@"启用" control:self.swMaster];
    row1.frame = CGRectMake(0, y, 300, 40); [self.panel addSubview:row1]; y += 40;
    
    self.swDefense = [[UISwitch alloc] init];
    self.swDefense.on = game.autoDefense;
    [self.swDefense addTarget:self action:@selector(onSwitchChanged) forControlEvents:UIControlEventValueChanged];
    UIView *row2 = [self makeRow:@"自动防御" control:self.swDefense];
    row2.frame = CGRectMake(0, y, 300, 40); [self.panel addSubview:row2]; y += 40;
    
    self.swCounter = [[UISwitch alloc] init];
    self.swCounter.on = game.autoCounter;
    [self.swCounter addTarget:self action:@selector(onSwitchChanged) forControlEvents:UIControlEventValueChanged];
    UIView *row3 = [self makeRow:@"二次反击" control:self.swCounter];
    row3.frame = CGRectMake(0, y, 300, 40); [self.panel addSubview:row3]; y += 40;
    
    self.swDebug = [[UISwitch alloc] init];
    self.swDebug.on = game.debug;
    [self.swDebug addTarget:self action:@selector(onSwitchChanged) forControlEvents:UIControlEventValueChanged];
    UIView *row4 = [self makeRow:@"调试日志" control:self.swDebug];
    row4.frame = CGRectMake(0, y, 300, 40); [self.panel addSubview:row4]; y += 44;
    
    CGFloat bw = 140, bh = 34;
    UIButton *btnReload = [self makeButton:@"重载配置" action:@selector(onReload)];
    btnReload.frame = CGRectMake(10, y, bw, bh); [self.panel addSubview:btnReload];
    UIButton *btnDump = [self makeButton:@"Dump IL2CPP" action:@selector(onDump)];
    btnDump.frame = CGRectMake(160, y, bw, bh); [self.panel addSubview:btnDump]; y += bh + 8;
    UIButton *btnTest = [self makeButton:@"测试触摸" action:@selector(onTestTap)];
    btnTest.frame = CGRectMake(10, y, bw, bh); [self.panel addSubview:btnTest];
    UIButton *btnHide = [self makeButton:@"隐藏面板" action:@selector(togglePanel)];
    btnHide.frame = CGRectMake(160, y, bw, bh); [self.panel addSubview:btnHide]; y += bh + 8;
    
    self.statusLabel = [self makeLabel:@"" font:[UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular]
                                 color:[UIColor colorWithRed:0.65 green:0.95 blue:0.7 alpha:1]];
    self.statusLabel.frame = CGRectMake(10, y, 290, 140);
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.panel addSubview:self.statusLabel];
    
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGSize size = self.view.bounds.size;
    if (!self.handle.userInteractionEnabled) return;
    CGRect hf = self.handle.frame;
    if (hf.origin.x == 0 && hf.origin.y == 0) {
        hf.origin = CGPointMake(safe.left + 8, safe.top + 8);
        self.handle.frame = hf;
    }
    CGFloat pw = MIN(310, size.width - 32);
    CGFloat ph = MIN(430, size.height - safe.top - safe.bottom - 90);
    if (ph < 260) ph = MIN(430, size.height - 20);
    CGFloat px = safe.left + 16;
    CGFloat py = MIN(safe.top + 64, MAX(8, size.height - ph - safe.bottom - 8));
    self.panel.frame = CGRectMake(px, py, pw, ph);
}

- (void)togglePanel {
    self.panel.hidden = !self.panel.hidden;
}

- (void)onHandlePan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.view];
    CGPoint c = self.handle.center;
    c.x += t.x; c.y += t.y;
    [g setTranslation:CGPointZero inView:self.view];
    CGSize size = self.view.bounds.size;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    c.x = MIN(MAX(c.x, safe.left + 24), size.width - safe.right - 24);
    c.y = MIN(MAX(c.y, safe.top + 24), size.height - safe.bottom - 24);
    self.handle.center = c;
}

- (void)onSwitchChanged {
    BGGame *game = BGGame.shared;
    game.masterEnabled = self.swMaster.on;
    game.autoDefense = self.swDefense.on;
    game.autoCounter = self.swCounter.on;
    game.debug = self.swDebug.on;
    BGConfig.shared.bindings.masterEnabled = self.swMaster.on;
    BGConfig.shared.bindings.autoDefense = self.swDefense.on;
    BGConfig.shared.bindings.autoCounter = self.swCounter.on;
    BGConfig.shared.bindings.debugLog = self.swDebug.on;
    [BGConfig.shared persistUi];
}

- (void)onReload {
    [BGGame.shared reloadConfig];
    self.swMaster.on = BGGame.shared.masterEnabled;
    self.swDefense.on = BGGame.shared.autoDefense;
    self.swCounter.on = BGGame.shared.autoCounter;
    self.swDebug.on = BGGame.shared.debug;
}

- (void)onDump {
    self.statusLabel.text = @"dumping il2cpp ...";
    [BGGame.shared dumpIl2CppWithCompletion:^(NSString *message) {
        self.statusLabel.text = message;
    }];
}

- (void)onTestTap {
    [BGGame.shared testTap];
}

- (void)refresh {
    self.statusLabel.text = [NSString stringWithFormat:@"%@\n%@", BGGame.shared.statusText, BGGame.shared.logText ?: @""];
}

- (void)dealloc {
    [self.timer invalidate];
}
@end

static UIWindow *gOverlayWindow = nil;

@interface BGOverlayWindow : UIWindow
@end
@implementation BGOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    return (v == self) ? nil : v;
}
@end

static void BGInstallOverlay(void) {
    if (gOverlayWindow) {
        NSArray<UIWindow *> *wins = UIApplication.sharedApplication.windows;
        if (wins.count) return;
    }
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:[UIWindowScene class]] && s.activationState == UISceneActivationStateForegroundActive) {
            scene = (UIWindowScene *)s;
            break;
        }
    }
    if (!scene) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:[UIWindowScene class]]) { scene = (UIWindowScene *)s; break; }
        }
    }
    BGOverlayWindow *win = nil;
    if (scene) {
        win = [[BGOverlayWindow alloc] initWithWindowScene:scene];
    } else {
        win = [[BGOverlayWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    }
    win.frame = UIScreen.mainScreen.bounds;
    win.windowLevel = UIWindowLevelAlert + 100;
    win.backgroundColor = [UIColor clearColor];
    win.rootViewController = [[BGOverlayController alloc] init];
    win.hidden = NO;
    gOverlayWindow = win;
}

#pragma mark - Entry

__attribute__((constructor))
static void BGEntry(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[BGGame shared] start];
        });
    });
}
