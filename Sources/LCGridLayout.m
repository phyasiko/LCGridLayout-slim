// LCGridLayout: standalone host-only UI overlay for LiveContainer 3.8.0.
// Development source. A successful build is NOT a substitute for device validation.
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreHaptics/CoreHaptics.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <unistd.h>

static NSString *const LGColumns = @"LCGridLayout.columns";
static NSString *const LGNames = @"LCGridLayout.showNames";
static NSString *const LGNative = @"LCGridLayout.nativeList";
static NSString *const LGCompactTop = @"LCGridLayout.compactTop";
static NSString *const LGOrder = @"LCGridLayout.order";
static NSString *const LGSpaces = @"LCGridLayout.spaces";
static NSString *const LGHomeSpace = @"home";
static NSString *LGSessionSpaceID;
static NSString *const LGTitleX = @"LCGridLayout.titleX";
static NSString *const LGTitleFont = @"LCGridLayout.titleFont";
static NSString *const LGIconScale = @"LCGridLayout.iconScale";
static NSString *const LGAppearance = @"LCGridLayout.appearance";
static NSString *const LGCustomizations = @"LCGridLayout.customizations";
static CFTimeInterval LGStartTime;
// Mode is shared by rebuilt overlays, but never restored across process launches.
static BOOL LGSessionNativeMode = NO;
static BOOL LGSessionHiddenUnlocked = NO;

static CGFloat LGClampedIconScale(CGFloat scale) {
    return isfinite(scale) && scale > 0 ? MIN(1.25, MAX(0.75, scale)) : 1.0;
}
static CGFloat LGIconSide(CGFloat cellWidth, BOOL pad, CGFloat scale) {
    // Home-screen proportions, with a slightly larger phone default than the old 60pt cap.
    return floor(MIN(MAX(0, cellWidth - 8), (pad ? 76 : 64) * LGClampedIconScale(scale)));
}
static CGFloat LGFooterHeight(CGFloat lineHeight) { return MAX(44, ceil(lineHeight + 12)); }
static NSUInteger LGNextTapCount(NSUInteger count, CFTimeInterval previous, CFTimeInterval now) {
    return count > 0 && now >= previous && now - previous <= 0.65 ? count + 1 : 1;
}
static UIUserInterfaceStyle LGPreferredAppearance(void) {
    NSInteger style = [NSUserDefaults.standardUserDefaults integerForKey:LGAppearance];
    return style == UIUserInterfaceStyleLight || style == UIUserInterfaceStyleDark ? style : UIUserInterfaceStyleUnspecified;
}
static id LGGet(id object, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    return [object respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(object, sel) : nil;
}
static NSString *LGLogPath(void) {
    NSURL *library = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
    return [library URLByAppendingPathComponent:@"Logs/LCGridLayout.log"].path;
}
static void LGLog(NSString *message) {
    NSLog(@"[LCGridLayout] %@", message);
    NSURL *url = [NSURL fileURLWithPath:LGLogPath()];
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *data = [[NSString stringWithFormat:@"%@ pid=%d %@\n", NSDate.date, getpid(), message] dataUsingEncoding:NSUTF8StringEncoding];
    // Bounded, plugin-owned log only; no application names or container paths.
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
    if (!attrs || [attrs fileSize] > 131072) { [data writeToURL:url atomically:YES]; return; }
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:url.path];
    @try { [file seekToEndOfFile]; [file writeData:data]; [file closeFile]; } @catch (__unused NSException *e) {}
}
// One retained engine, created on demand, with no audio events or audio-session
// category changes. A successful API request never proves physical vibration.
@interface LGHaptics : NSObject
@property(nonatomic, strong) CHHapticEngine *engine;
@property(nonatomic, strong) id<CHHapticPatternPlayer> player;
@property(nonatomic) BOOL ready;
@property(nonatomic) BOOL starting;
+ (instancetype)shared;
- (void)playInView:(UIView *)view systemOnly:(BOOL)systemOnly completion:(void (^)(NSString *))completion;
@end
@implementation LGHaptics
+ (instancetype)shared {
    static LGHaptics *haptics;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ haptics = [self new]; });
    return haptics;
}
- (void)systemFeedbackInView:(UIView *)view {
    static char generatorKey;
    UIImpactFeedbackGenerator *generator = objc_getAssociatedObject(view, &generatorKey);
    if (!generator) {
        if (@available(iOS 17.5, *)) {
            generator = [UIImpactFeedbackGenerator feedbackGeneratorWithStyle:UIImpactFeedbackStyleHeavy forView:view];
        } else {
            generator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
        }
        objc_setAssociatedObject(view, &generatorKey, generator, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [generator prepare];
    [generator impactOccurredWithIntensity:1.0];
    LGLog(@"Haptics UIKit request sent; physical output unconfirmed");
}
- (void)failedAtStage:(NSString *)stage error:(NSError *)error view:(UIView *)view completion:(void (^)(NSString *))completion {
    self.ready = NO;
    self.player = nil;
    LGLog([NSString stringWithFormat:@"Haptics %@ failed: %@/%ld", stage, error.domain ?: @"unknown", (long)error.code]);
    if (view.window && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) [self systemFeedbackInView:view];
    if (completion) completion(@"短震请求失败，已尝试系统触感。请导出调试日志以便排查。");
}
- (void)playPatternInView:(UIView *)view completion:(void (^)(NSString *))completion {
    NSError *error = nil;
    if (!self.player) {
        CHHapticEvent *event = [[CHHapticEvent alloc] initWithEventType:CHHapticEventTypeHapticTransient parameters:@[
            [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticIntensity value:1.0],
            [[CHHapticEventParameter alloc] initWithParameterID:CHHapticEventParameterIDHapticSharpness value:0.65]
        ] relativeTime:0];
        CHHapticPattern *pattern = [[CHHapticPattern alloc] initWithEvents:@[event] parameters:@[] error:&error];
        if (pattern) self.player = [self.engine createPlayerWithPattern:pattern error:&error];
    }
    if (!self.player || ![self.player startAtTime:CHHapticTimeImmediate error:&error]) {
        [self failedAtStage:@"player" error:error view:view completion:completion];
        return;
    }
    LGLog(@"Haptics Core Haptics request accepted; physical output unconfirmed");
    if (completion) completion(@"已发送短震请求。若没有触感，请试「系统触感」并导出日志。");
}
- (void)playInView:(UIView *)view systemOnly:(BOOL)systemOnly completion:(void (^)(NSString *))completion {
    if (!view.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        LGLog(@"Haptics skipped: view detached or application inactive");
        if (completion) completion(@"请在 LiveContainer 前台页面重试。");
        return;
    }
    if (systemOnly) {
        [self systemFeedbackInView:view];
        if (completion) completion(@"已发送系统触感请求。若仍无触感，请导出调试日志。");
        return;
    }
    if (!self.engine) {
        BOOL supported = CHHapticEngine.capabilitiesForHardware.supportsHaptics;
        LGLog([NSString stringWithFormat:@"Haptics supportsHaptics=%d iOS=%@", supported, UIDevice.currentDevice.systemVersion]);
        if (!supported) {
            [self systemFeedbackInView:view];
            if (completion) completion(@"系统报告当前环境不支持短震，已尝试系统触感。请导出日志。");
            return;
        }
        NSError *error = nil;
        self.engine = [[CHHapticEngine alloc] initAndReturnError:&error];
        if (!self.engine) {
            [self failedAtStage:@"init" error:error view:view completion:completion];
            return;
        }
        self.engine.playsHapticsOnly = YES;
        self.engine.autoShutdownEnabled = YES;
        __weak typeof(self) weakSelf = self;
        self.engine.stoppedHandler = ^(CHHapticEngineStoppedReason reason) {
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.ready = NO;
                LGLog([NSString stringWithFormat:@"Haptics engine stopped: %ld", (long)reason]);
            });
        };
        self.engine.resetHandler = ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.ready = NO;
                weakSelf.player = nil;
                LGLog(@"Haptics engine reset; will recreate player on next interaction");
            });
        };
    }
    if (self.ready) {
        [self playPatternInView:view completion:completion];
        return;
    }
    if (self.starting) {
        if (completion) completion(@"正在准备触觉反馈，请稍后重试。");
        return;
    }
    self.starting = YES;
    CFTimeInterval requestedAt = CACurrentMediaTime();
    __weak UIView *weakView = view;
    [self.engine startWithCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.starting = NO;
            self.ready = error == nil;
            if (error) LGLog([NSString stringWithFormat:@"Haptics start result: %@/%ld", error.domain, (long)error.code]);
            UIView *currentView = weakView;
            // Do not deliver a late pulse after the user has left the interaction.
            if (!currentView.window || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
                CACurrentMediaTime() - requestedAt > 0.5) {
                LGLog(@"Haptics pending pulse discarded (expired or inactive)");
                if (completion) completion(@"本次触觉请求已过期，请重试。");
                return;
            }
            if (error) [self failedAtStage:@"start" error:error view:currentView completion:completion];
            else [self playPatternInView:currentView completion:completion];
        });
    }];
}
@end
static void LGInteractionFeedback(UIView *view) {
    [LGHaptics.shared playInView:view systemOnly:NO completion:nil];
}

static NSString *LGDetectedVersion;

// Numeric semantic-version comparison; "3.8.11" > "3.8.2" > "3.8.0".
static BOOL LGVersionAtLeast(NSString *version, NSString *minimum) {
    NSArray<NSString *> *have = [version componentsSeparatedByString:@"."];
    NSArray<NSString *> *need = [minimum componentsSeparatedByString:@"."];
    NSUInteger count = MAX(have.count, need.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger a = i < have.count ? have[i].integerValue : 0;
        NSInteger b = i < need.count ? need[i].integerValue : 0;
        if (a != b) return a > b;
    }
    return YES;
}

static BOOL LGHost(void) {
    // Runtime host state is essential: guest processes may also contain LC frameworks.
    Class defaults = NSUserDefaults.class;
    SEL liveProcess = NSSelectorFromString(@"isLiveProcess");
    if (![defaults respondsToSelector:liveProcess] ||
        ![defaults respondsToSelector:NSSelectorFromString(@"lcGuestAppId")]) return NO;
    if (((BOOL (*)(id, SEL))objc_msgSend)(defaults, liveProcess)) return NO;
    if (LGGet(defaults, @"lcGuestAppId") != nil) return NO;
    NSBundle *bundle = LGGet(defaults, @"lcMainBundle");
    NSString *version = bundle.infoDictionary[@"CFBundleShortVersionString"];
    // Accept 3.8.0 and every later release/nightly (3.8.2, 3.8.11, 3.9.x, ...).
    // The APIs this plugin relies on (LCUtils, generateIconForBundleURL:,
    // livecontainer-launch, LCLoadTweaksToSelf) are unchanged across 3.8.x.
    if (![version isKindOfClass:NSString.class] || !LGVersionAtLeast(version, @"3.8.0")) return NO;
    LGDetectedVersion = version;
    return NSClassFromString(@"LCUtils") != Nil;
}
static NSDictionary *LGPlist(NSURL *url) {
    return [NSDictionary dictionaryWithContentsOfURL:url];
}
typedef NS_ENUM(NSInteger, LGEntryState) {
    LGEntryStateOK,
    LGEntryStateHidden,
    LGEntryStateDamaged
};
// Single source of truth for "may this app be shown / launched from the grid".
// Damaged or ambiguous metadata fails closed.
static LGEntryState LGStateFor(NSDictionary *info, NSDictionary *meta, BOOL metaOnDisk) {
    if (!info || (metaOnDisk && !meta)) return LGEntryStateDamaged;
    if ([info[@"isHidden"] boolValue] || [meta[@"isHidden"] boolValue]) return LGEntryStateHidden;
    return LGEntryStateOK;
}
static LGEntryState LGEntryStateFor(NSURL *url) {
    NSURL *metaURL = [url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    return LGStateFor(LGPlist([url URLByAppendingPathComponent:@"Info.plist"]),
                      LGPlist(metaURL),
                      [NSFileManager.defaultManager fileExistsAtPath:metaURL.path]);
}

// Version is derived from the dylib's own file name (e.g. LCGridLayout_v4.dylib),
// so the log always names the build that is actually loaded.
static NSString *LGLoadedName(void) {
    Dl_info info;
    if (dladdr((const void *)&LGLoadedName, &info) && info.dli_fname) {
        return [NSString stringWithUTF8String:info.dli_fname].lastPathComponent;
    }
    return @"LCGridLayout";
}

static NSString *LGBackgroundPath(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [support URLByAppendingPathComponent:@"LCGridLayout" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"background.jpg"].path;
}

static NSUserDefaults *LGAppGroupDefaults(void) {
    NSString *groupID = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupID");
    if (![groupID isKindOfClass:NSString.class] || groupID.length == 0) return nil;
    return [[NSUserDefaults alloc] initWithSuiteName:groupID];
}

@interface LGEntry : NSObject
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *originalName;
@property(nonatomic, copy) NSString *folder;
@property(nonatomic, copy) NSString *bundleId;
@property(nonatomic, copy) NSDictionary *iconMetadata;
@property(nonatomic, copy) NSString *iconRevision;
// LCDataUUID from LCAppInfo.plist — the data container LiveContainer would use
// for this app by default. The native launch route needs it, otherwise it falls
// back to whatever container another app had selected.
@property(nonatomic, copy) NSString *container;
// Launch preferences read straight from LCAppInfo.plist. LiveContainer decides
// between "multitask window" and "classic (restart into guest)" per app, and the
// grid has to make the same call or a user who enabled multitasking gets the old
// behaviour for every icon.
@property(nonatomic) NSInteger multitaskSpecified;   // 0 default / 1 no / 2 yes
@property(nonatomic) BOOL classicMode;
@property(nonatomic) BOOL jitNeeded;
@property(nonatomic) BOOL locked;
@property(nonatomic) BOOL shared;
@property(nonatomic) BOOL hidden;
@end
@implementation LGEntry
@end

static NSString *LGCustomizationKey(LGEntry *entry) {
    // No absolute sandbox path: it changes after reinstall/signing. Keep local/shared separate.
    return [NSString stringWithFormat:@"%@:%@:%@", entry.shared ? @"shared" : @"local", entry.bundleId ?: @"", entry.folder];
}
static NSDictionary *LGCustomization(LGEntry *entry) {
    id value = [NSUserDefaults.standardUserDefaults dictionaryForKey:LGCustomizations][LGCustomizationKey(entry)];
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
static void LGSaveCustomization(LGEntry *entry, NSDictionary *value) {
    NSMutableDictionary *all = [[NSUserDefaults.standardUserDefaults dictionaryForKey:LGCustomizations] mutableCopy] ?: [NSMutableDictionary new];
    if (value.count) all[LGCustomizationKey(entry)] = value;
    else [all removeObjectForKey:LGCustomizationKey(entry)];
    [NSUserDefaults.standardUserDefaults setObject:all forKey:LGCustomizations];
}
static NSURL *LGCustomIconURL(id filename) {
    // Only plugin-owned, flat PNG filenames may resolve under Icons/.
    if (![filename isKindOfClass:NSString.class] || ![filename length] ||
        ![filename isEqualToString:[filename lastPathComponent]] || ![[filename pathExtension] isEqualToString:@"png"]) return nil;
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"LCGridLayout/Icons" isDirectory:YES] URLByAppendingPathComponent:filename];
}
static void LGRemoveCustomIcon(id filename) {
    NSURL *url = LGCustomIconURL(filename);
    if (!url || ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return;
    NSError *error = nil;
    if (![NSFileManager.defaultManager removeItemAtURL:url error:&error]) LGLog(@"Unable to remove an obsolete custom icon");
}

static BOOL LGValidCustomName(id name) {
    if (![name isKindOfClass:NSString.class] || ![name length] || [name length] > 80) return NO;
    // LC also passes displayName to JIT-provider URLs, some without escaping it.
    return [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
           [name rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"&#%?="]].location == NSNotFound;
}
static NSString *LGNativeCustomizationKey(NSString *path, NSString *bundleId) {
    NSString *parent = path.stringByDeletingLastPathComponent;
    BOOL shared = [parent hasSuffix:@"/LiveContainer/Applications"];
    if (!shared && ![parent hasSuffix:@"/Documents/Applications"]) return nil;
    if (![path.pathExtension isEqualToString:@"app"]) return nil;
    return [NSString stringWithFormat:@"%@:%@:%@", shared ? @"shared" : @"local", bundleId ?: @"", path.lastPathComponent];
}
static NSDictionary *LGNativeCustomization(id appInfo) {
    NSDictionary *all = [NSUserDefaults.standardUserDefaults dictionaryForKey:LGCustomizations];
    if (!all.count) return nil;
    NSString *path = LGGet(appInfo, @"bundlePath");
    if (![path isKindOfClass:NSString.class]) return nil;
    NSString *candidate = LGNativeCustomizationKey(path, @"");
    if (!candidate) return nil; // Excludes the built-in SideStore and installation staging folders.
    static char identityKey;
    NSDictionary *identity = objc_getAssociatedObject(appInfo, &identityKey);
    if (![identity[@"path"] isEqualToString:path]) {
        // Only customized folders need a disk read. LC's bundleIdentifier getter
        // can differ from Info.plist when "Use LC Bundle ID" is enabled.
        NSString *scope = [[candidate componentsSeparatedByString:@":"] firstObject];
        BOOL customized = NO;
        for (id key in all) {
            if ([key isKindOfClass:NSString.class] && [key hasPrefix:[scope stringByAppendingString:@":"]] &&
                [key hasSuffix:[@":" stringByAppendingString:path.lastPathComponent]]) { customized = YES; break; }
        }
        if (!customized) return nil;
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
        if (!info) return nil;
        NSString *key = LGNativeCustomizationKey(path, info[@"CFBundleIdentifier"]);
        identity = @{@"path":path, @"key":key};
        objc_setAssociatedObject(appInfo, &identityKey, identity, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    id value = all[identity[@"key"]];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static BOOL LGNativeHooksInstalled;
static NSCache *LGNativeIcons;
static id (*LGOriginalDisplayName)(id, SEL);
static id (*LGOriginalNativeIcon)(id, SEL, BOOL);
static id LGNativeDisplayName(id object, SEL selector) {
    id name = LGNativeCustomization(object)[@"name"];
    return LGValidCustomName(name) ? name : LGOriginalDisplayName(object, selector);
}
static id LGNativeIcon(id object, SEL selector, BOOL dark) {
    id filename = LGNativeCustomization(object)[@"icon"];
    NSURL *url = LGCustomIconURL(filename);
    static char colorKey;
    id old = objc_getAssociatedObject(object, &colorKey);
    if ((old || url) && ![old isEqual:filename]) {
        // Keep LC's dynamic banner colors in sync without deleting its original icon cache.
        for (NSString *name in @[@"setCachedColor:", @"setCachedColorDark:"]) {
            SEL setter = NSSelectorFromString(name);
            if ([object respondsToSelector:setter]) ((void (*)(id, SEL, id))objc_msgSend)(object, setter, nil);
        }
        objc_setAssociatedObject(object, &colorKey, url ? filename : nil, OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
    if (url) {
        id image = [LGNativeIcons objectForKey:filename];
        if (!image) {
            image = [UIImage imageWithContentsOfFile:url.path];
            if (!image) LGLog(@"Native custom icon missing/invalid; using original");
            [LGNativeIcons setObject:image ?: NSNull.null forKey:filename cost:1024 * 1024];
        }
        if ([image isKindOfClass:UIImage.class]) return image;
    }
    return LGOriginalNativeIcon(object, selector, dark);
}
static BOOL LGNativeMethodMatches(Method method, BOOL takesBool) {
    if (!method || method_getNumberOfArguments(method) != (takesBool ? 3 : 2)) return NO;
    char type[16] = {0};
    method_getReturnType(method, type, sizeof(type));
    if (type[0] != '@') return NO;
    if (takesBool) {
        method_getArgumentType(method, 2, type, sizeof(type));
        if (strcmp(type, @encode(BOOL)) != 0) return NO;
    }
    return YES;
}
static void LGInstallNativeCustomizationHooks(void) {
    if (LGNativeHooksInstalled) return;
    Class cls = NSClassFromString(@"LCAppInfo");
    Method name = class_getInstanceMethod(cls, NSSelectorFromString(@"displayName"));
    Method icon = class_getInstanceMethod(cls, NSSelectorFromString(@"iconIsDarkIcon:"));
    if (!LGNativeMethodMatches(name, NO) || !LGNativeMethodMatches(icon, YES) ||
        !LGNativeMethodMatches(class_getInstanceMethod(cls, NSSelectorFromString(@"bundlePath")), NO)) return;
    LGNativeIcons = [NSCache new];
    LGNativeIcons.countLimit = 32;
    LGNativeIcons.totalCostLimit = 32 * 1024 * 1024;
    LGOriginalDisplayName = (void *)method_setImplementation(name, (IMP)LGNativeDisplayName);
    LGOriginalNativeIcon = (void *)method_setImplementation(icon, (IMP)LGNativeIcon);
    LGNativeHooksInstalled = YES;
}

// Space records are immutable snapshots: a cancelled drag can restore the exact
// arrangement. Hidden apps are included in knownKeys, so locking never erases pages.
static NSUInteger LGSpaceIndex(NSArray<NSDictionary *> *spaces, NSString *spaceID) {
    return [spaces indexOfObjectPassingTest:^BOOL(NSDictionary *space, NSUInteger index, BOOL *stop) {
        return [space[@"id"] isEqual:spaceID];
    }];
}
static NSUInteger LGSpaceContainingApp(NSArray<NSDictionary *> *spaces, NSString *key) {
    if (!key.length) return NSNotFound;
    return [spaces indexOfObjectPassingTest:^BOOL(NSDictionary *space, NSUInteger index, BOOL *stop) {
        return [space[@"apps"] containsObject:key];
    }];
}
static NSArray<NSDictionary *> *LGNormalizeSpaces(id saved, NSArray<NSString *> *knownKeys) {
    NSSet *known = [NSSet setWithArray:knownKeys];
    NSMutableSet *seenApps = [NSMutableSet new], *seenPages = [NSMutableSet new];
    NSMutableArray *pages = [NSMutableArray new];
    for (id value in [saved isKindOfClass:NSArray.class] ? saved : @[]) {
        if (![value isKindOfClass:NSDictionary.class]) continue;
        id pageID = value[@"id"], items = value[@"apps"];
        if (![pageID isKindOfClass:NSString.class] || ![pageID length] || [pageID isEqual:@"search"] || [seenPages containsObject:pageID]) continue;
        [seenPages addObject:pageID];
        NSMutableArray *apps = [NSMutableArray new];
        for (id key in [items isKindOfClass:NSArray.class] ? items : @[]) {
            if (![key isKindOfClass:NSString.class] || ![known containsObject:key] || [seenApps containsObject:key]) continue;
            [apps addObject:key]; [seenApps addObject:key];
        }
        if (apps.count || [pageID isEqual:LGHomeSpace]) [pages addObject:@{@"id":pageID, @"apps":[apps copy]}];
    }
    if (LGSpaceIndex(pages, LGHomeSpace) == NSNotFound) [pages insertObject:@{@"id":LGHomeSpace, @"apps":@[]} atIndex:0];
    NSUInteger home = LGSpaceIndex(pages, LGHomeSpace);
    NSMutableArray *homeApps = [pages[home][@"apps"] mutableCopy];
    NSMutableArray *bounded = [NSMutableArray new];
    for (NSUInteger i = 0; i < pages.count; i++) {
        if ((i < home && home-i > 2) || (i > home && i-home > 2)) [homeApps addObjectsFromArray:pages[i][@"apps"]];
        else [bounded addObject:pages[i]];
    }
    for (NSString *key in knownKeys) {
        if (![seenApps containsObject:key]) { [homeApps addObject:key]; [seenApps addObject:key]; }
    }
    home = LGSpaceIndex(bounded, LGHomeSpace);
    bounded[home] = @{@"id":LGHomeSpace, @"apps":[homeApps copy]};
    return [bounded copy];
}
static NSArray<NSDictionary *> *LGMoveSpaceApp(NSArray<NSDictionary *> *spaces, NSString *key, NSString *destinationID, NSUInteger index) {
    if (LGSpaceIndex(spaces, destinationID) == NSNotFound || LGSpaceContainingApp(spaces, key) == NSNotFound) return spaces;
    NSMutableArray *result = [NSMutableArray new];
    for (NSDictionary *space in spaces) {
        NSMutableArray *apps = [space[@"apps"] mutableCopy];
        [apps removeObject:key];
        if ([space[@"id"] isEqual:destinationID]) [apps insertObject:key atIndex:MIN(index, apps.count)];
        [result addObject:@{@"id":space[@"id"], @"apps":[apps copy]}];
    }
    return [result copy]; // Empty pages survive until the drag commits or cancels.
}
static BOOL LGCanExtendSpace(NSArray<NSDictionary *> *spaces, NSInteger direction) {
    NSUInteger home = LGSpaceIndex(spaces, LGHomeSpace);
    if (home == NSNotFound) return NO;
    return direction == -1 ? home < 2 : (direction == 1 && spaces.count-home-1 < 2);
}
static NSArray<NSDictionary *> *LGTransferSpaceApp(NSArray<NSDictionary *> *spaces, NSString *key, NSString *sourceID, NSInteger direction, NSString *newPageID) {
    NSUInteger current = LGSpaceIndex(spaces, sourceID);
    if ((direction != -1 && direction != 1) || current == NSNotFound || LGSpaceContainingApp(spaces, key) != current) return spaces;
    NSInteger destination = (NSInteger)current + direction;
    if (destination < 0 || destination >= (NSInteger)spaces.count) {
        if (!LGCanExtendSpace(spaces, direction) || !newPageID.length || [newPageID isEqual:@"search"] || LGSpaceIndex(spaces, newPageID) != NSNotFound) return spaces;
        NSMutableArray *pages = [spaces mutableCopy];
        NSDictionary *page = @{@"id":newPageID, @"apps":@[]};
        if (direction < 0) { [pages insertObject:page atIndex:0]; destination = 0; }
        else { [pages addObject:page]; destination = pages.count-1; }
        spaces = pages;
    }
    NSDictionary *target = spaces[destination];
    return LGMoveSpaceApp(spaces, key, target[@"id"], [target[@"apps"] count]);
}
static NSInteger LGDragEdge(CGFloat x, CGFloat y, CGFloat width, CGFloat height) {
    if (width < 100 || y < 0 || y > height || x < -24 || x > width+24) return 0;
    return x < 28 ? -1 : (x > width-28 ? 1 : 0);
}

static NSUInteger LGCountHidden, LGCountAmbiguous, LGCountDamaged;
static NSDictionary *LGIconMetadata(NSDictionary *info);

static NSArray<LGEntry *> *LGReadApps(BOOL includeHidden) {
    NSFileManager *fm = NSFileManager.defaultManager;
    LGCountHidden = LGCountAmbiguous = LGCountDamaged = 0;
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSMutableArray<NSURL *> *roots = [NSMutableArray arrayWithObject:[docs URLByAppendingPathComponent:@"Applications"]];
    NSURL *group = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
    if (!group) group = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.SideStore.SideStore"];
    if (group) [roots addObject:[group URLByAppendingPathComponent:@"LiveContainer/Applications"]];
    NSMutableArray<LGEntry *> *result = [NSMutableArray new];
    NSMutableSet *seenPaths = [NSMutableSet new];
    NSMutableSet *ambiguousFolders = [NSMutableSet new];
    NSMutableSet *seenFolders = [NSMutableSet new];
    for (NSUInteger rootIndex = 0; rootIndex < roots.count; rootIndex++) {
        NSURL *root = roots[rootIndex];
        BOOL shared = rootIndex > 0;
        for (NSURL *url in [fm contentsOfDirectoryAtURL:root includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
            if (![url.pathExtension isEqual:@"app"] || [seenPaths containsObject:url.URLByResolvingSymlinksInPath.path]) continue;
            [seenPaths addObject:url.URLByResolvingSymlinksInPath.path];
            if ([seenFolders containsObject:url.lastPathComponent]) [ambiguousFolders addObject:url.lastPathComponent];
            [seenFolders addObject:url.lastPathComponent];
            NSURL *metaURL = [url URLByAppendingPathComponent:@"LCAppInfo.plist"];
            NSDictionary *info = LGPlist([url URLByAppendingPathComponent:@"Info.plist"]);
            NSDictionary *meta = LGPlist(metaURL);
            // Fail closed for damaged or ambiguous metadata, but count the reason so
            // the user can tell why an app visible in the native list is missing here.
            LGEntryState state = LGStateFor(info, meta, [fm fileExistsAtPath:metaURL.path]);
            if (state == LGEntryStateDamaged) { LGCountDamaged++; continue; }
            if (state == LGEntryStateHidden) {
                LGCountHidden++;
                if (!includeHidden) continue;
            }
            LGEntry *entry = [LGEntry new];
            entry.url = url;
            entry.folder = url.lastPathComponent;
            entry.bundleId = info[@"CFBundleIdentifier"];
            entry.iconMetadata = LGIconMetadata(info);
            entry.shared = shared;
            entry.hidden = (state == LGEntryStateHidden);
            entry.locked = [meta[@"isLocked"] boolValue];
            entry.multitaskSpecified = [meta[@"MultitaskSpecified"] integerValue];
            entry.classicMode = [meta[@"classicMode"] boolValue];
            entry.jitNeeded = [meta[@"isJITNeeded"] boolValue];
            id container = meta[@"LCDataUUID"];
            if ([container isKindOfClass:NSString.class] && [container length] > 0) {
                entry.container = container;
            } else {
                // Older records have no LCDataUUID. LC itself accepts an explicit
                // container, so infer it when there is exactly one.
                id list = meta[@"LCContainers"];
                NSMutableArray<NSString *> *names = [NSMutableArray new];
                if ([list isKindOfClass:NSArray.class]) {
                    for (id item in list) {
                        id name = [item isKindOfClass:NSDictionary.class] ? ((NSDictionary *)item)[@"folderName"] : nil;
                        if ([name isKindOfClass:NSString.class] && [name length] > 0) [names addObject:name];
                    }
                }
                if (names.count == 1) entry.container = names.firstObject;
            }
            entry.name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: entry.folder.stringByDeletingPathExtension;
            if (![entry.name isKindOfClass:NSString.class]) entry.name = entry.folder;
            entry.originalName = entry.name;
            id customName = LGCustomization(entry)[@"name"];
            if ([customName isKindOfClass:NSString.class] && [customName length]) entry.name = customName;
            [result addObject:entry];
        }
    }
    // The native launch route identifies a folder, not its storage root. Do not
    // offer ambiguous folders that could open a different local/shared app.
    NSUInteger beforeFilter = result.count;
    [result filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LGEntry *entry, NSDictionary *bindings) {
        return ![ambiguousFolders containsObject:entry.folder];
    }]];
    LGCountAmbiguous = beforeFilter - result.count;
    NSArray<NSString *> *savedOrder = [NSUserDefaults.standardUserDefaults arrayForKey:LGOrder];
    NSMutableDictionary<NSString *, NSNumber *> *rank = [NSMutableDictionary new];
    for (NSString *folder in savedOrder) {
        if ([folder isKindOfClass:NSString.class]) rank[folder] = @(rank.count);
    }
    [result sortUsingComparator:^NSComparisonResult(LGEntry *a, LGEntry *b) {
        if (a.hidden != b.hidden) return a.hidden ? NSOrderedDescending : NSOrderedAscending;
        NSNumber *rankA = rank[a.folder], *rankB = rank[b.folder];
        if (rankA && rankB) return rankA.integerValue < rankB.integerValue ? NSOrderedAscending : NSOrderedDescending;
        if (rankA) return NSOrderedAscending;
        if (rankB) return NSOrderedDescending;
        return [a.name localizedStandardCompare:b.name];
    }];
    return result;
}

#pragma mark - Final rendered icon cache

static NSString *LGIconDigest(id components) {
    if (![NSJSONSerialization isValidJSONObject:components]) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:components options:NSJSONWritingSortedKeys error:nil];
    if (!data) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    static const char hex[] = "0123456789abcdef";
    char key[2 * sizeof(digest)];
    for (NSUInteger i = 0; i < sizeof(digest); i++) {
        key[2*i] = hex[digest[i] >> 4];
        key[2*i+1] = hex[digest[i] & 15];
    }
    return [[NSString alloc] initWithBytes:key length:sizeof(key) encoding:NSASCIIStringEncoding];
}
static NSArray *LGIconFileStamp(NSURL *url) {
    struct stat value;
    if (!url || stat(url.fileSystemRepresentation, &value) != 0) return @[@"missing"];
    // Metadata only: never hash an entire Assets.car on the main thread.
    return @[@(value.st_size), @(value.st_mtimespec.tv_sec), @(value.st_mtimespec.tv_nsec),
             @(value.st_ctimespec.tv_sec), @(value.st_ctimespec.tv_nsec), @(value.st_ino)];
}
static NSDictionary *LGIconMetadata(NSDictionary *info) {
    NSMutableDictionary *metadata = [NSMutableDictionary new];
    for (NSString *key in @[@"CFBundleShortVersionString", @"CFBundleVersion", @"CFBundleIcons", @"CFBundleIcons~ipad", @"CFBundleIconFiles", @"CFBundleIconFile", @"CFBundleIconName"]) {
        id value = info[key];
        if (value && [NSJSONSerialization isValidJSONObject:@[value]]) metadata[key] = value;
    }
    return metadata;
}
static void LGDeclaredIconPaths(id value, NSMutableSet<NSString *> *paths) {
    if ([value isKindOfClass:NSDictionary.class]) {
        for (id child in [value allValues]) LGDeclaredIconPaths(child, paths);
    } else if ([value isKindOfClass:NSArray.class]) {
        for (id child in value) LGDeclaredIconPaths(child, paths);
    } else if ([value isKindOfClass:NSString.class] && [value length] && ![value isAbsolutePath] &&
               ![[value pathComponents] containsObject:@".."]) {
        for (NSString *suffix in @[@"", @".png", @"@2x.png", @"@3x.png", @".icon"]) [paths addObject:[value stringByAppendingString:suffix]];
    }
}
static NSString *LGIconResourceRevision(NSURL *bundleURL, NSDictionary *metadata) {
    NSMutableSet<NSString *> *paths = [NSMutableSet setWithObject:@"Assets.car"];
    // Also cover icons with nonstandard names. Exclude LC's border=YES caches:
    // their creation must neither invalidate our border=NO rendering nor be reused.
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:bundleURL.path error:nil]) {
        if ([@[@"LCAppIconLight.png", @"LCAppIconDark.png"] containsObject:name]) continue;
        if ([@[@"png", @"car", @"icon", @"icns"] containsObject:name.pathExtension.lowercaseString]) [paths addObject:name];
    }
    for (NSString *key in @[@"CFBundleIcons", @"CFBundleIcons~ipad", @"CFBundleIconFiles", @"CFBundleIconFile", @"CFBundleIconName"]) LGDeclaredIconPaths(metadata[key], paths);
    NSMutableArray *stamps = [NSMutableArray new];
    for (NSString *name in [paths.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSURL *url = [bundleURL URLByAppendingPathComponent:name];
        [stamps addObject:@[name, LGIconFileStamp(url)]];
        // Icon Composer packages are small directories; include their leaf metadata.
        // Do not walk the application bundle, Frameworks, or arbitrary subdirectories.
        if ([name.pathExtension.lowercaseString isEqual:@"icon"]) {
            struct stat package;
            if (lstat(url.fileSystemRepresentation, &package) != 0 || !S_ISDIR(package.st_mode)) continue;
            NSDirectoryEnumerator *files = [NSFileManager.defaultManager enumeratorAtURL:url includingPropertiesForKeys:@[NSURLIsSymbolicLinkKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
            for (NSURL *file in files) {
                NSNumber *symlink = nil; [file getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:nil];
                if (symlink.boolValue) { [files skipDescendants]; continue; }
                NSString *relative = [file.path substringFromIndex:url.path.length];
                [stamps addObject:@[[name stringByAppendingString:relative], LGIconFileStamp(file)]];
            }
        }
    }
    // Directory enumeration order is not stable; sort all resource records by path.
    NSArray *records = [stamps sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    return LGIconDigest(@[metadata ?: @{}, records]);
}
static UIUserInterfaceStyle LGResolvedIconStyle(UIUserInterfaceStyle preferred, UIUserInterfaceStyle view, UIUserInterfaceStyle window) {
    for (NSNumber *candidate in @[@(preferred), @(view), @(window)]) {
        NSInteger style = candidate.integerValue;
        if (style == UIUserInterfaceStyleLight || style == UIUserInterfaceStyleDark) return style;
    }
    return UIUserInterfaceStyleUnspecified;
}
static NSString *LGRenderedIconKey(NSString *identity, NSString *revision, UIUserInterfaceStyle style, CGFloat scale, NSString *custom, NSString *environment) {
    if (!identity || !revision || !environment || !isfinite(scale) || scale <= 0 ||
        (style != UIUserInterfaceStyleLight && style != UIUserInterfaceStyleDark)) return nil;
    return LGIconDigest(@[@"grid-render-v1;hasBorder=NO", identity, revision, @(style), @(scale), custom ?: @"", environment]);
}
static BOOL LGIconRequestMatches(NSString *requested, NSString *current) {
    return requested.length && current.length && [requested isEqualToString:current];
}
static NSURL *LGRenderedIconURL(NSURL *directory, NSString *key) {
    if (key.length != 64 || [key rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location != NSNotFound) return nil;
    return [directory URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"png"]];
}
static CGImageRef LGReadRenderedPNG(NSURL *url) CF_RETURNS_RETAINED {
    struct stat value;
    if (!url || lstat(url.fileSystemRepresentation, &value) != 0 || !S_ISREG(value.st_mode) || value.st_size <= 0 || value.st_size > 4*1024*1024) return NULL;
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    NSUInteger width = [properties[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger height = [properties[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    CGImageRef image = NULL;
    if (CGImageSourceGetType(source) && CFEqual(CGImageSourceGetType(source), CFSTR("public.png")) && CGImageSourceGetStatusAtIndex(source, 0) == kCGImageStatusComplete && width && height && width <= 1024 && height <= 1024) {
        image = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES});
    }
    CFRelease(source);
    return image;
}
static BOOL LGWriteRenderedPNG(CGImageRef image, NSURL *url) {
    NSMutableData *data = [NSMutableData new];
    CGImageDestinationRef destination = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, CFSTR("public.png"), 1, NULL);
    if (!destination) return NO;
    CGImageDestinationAddImage(destination, image, NULL);
    BOOL encoded = CGImageDestinationFinalize(destination);
    CFRelease(destination);
    return encoded && data.length <= 4*1024*1024 &&
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil] &&
        [data writeToURL:url options:NSDataWritingAtomic error:nil];
}
static void LGTrimRenderedIcons(NSURL *directory, NSUInteger maxFiles, unsigned long long maxBytes) {
    NSMutableArray *files = [NSMutableArray new];
    unsigned long long bytes = 0;
    for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil]) {
        if (![url.pathExtension isEqual:@"png"] || !LGRenderedIconURL(directory, url.lastPathComponent.stringByDeletingPathExtension)) continue;
        struct stat value;
        if (lstat(url.fileSystemRepresentation, &value) != 0 || !S_ISREG(value.st_mode)) continue;
        [files addObject:@{@"url":url, @"size":@(value.st_size), @"time":@(value.st_mtimespec.tv_sec)}];
        bytes += value.st_size;
    }
    [files sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"time"] compare:b[@"time"]]; }];
    NSUInteger remaining = files.count;
    for (NSDictionary *file in files) {
        if (remaining <= maxFiles && bytes <= maxBytes) break;
        if ([NSFileManager.defaultManager removeItemAtURL:file[@"url"] error:nil]) { remaining--; bytes -= [file[@"size"] unsignedLongLongValue]; }
    }
}

@interface LGRenderedIconCache : NSObject
@property(nonatomic, strong) NSCache<NSString *, UIImage *> *memory;
@property(nonatomic, strong) NSURL *directory;
@property(nonatomic, strong) dispatch_queue_t ioQueue;
+ (instancetype)shared;
- (instancetype)initWithDirectory:(NSURL *)directory;
- (UIImage *)imageForKey:(NSString *)key scale:(CGFloat)scale;
- (void)storeImage:(UIImage *)image key:(NSString *)key persist:(BOOL)persist;
@end
@implementation LGRenderedIconCache
+ (instancetype)shared {
    static LGRenderedIconCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *root = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
        cache = [[self alloc] initWithDirectory:[root URLByAppendingPathComponent:@"LCGridLayout/RenderedIcons-v1" isDirectory:YES]];
    });
    return cache;
}
- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) {
        _directory = directory;
        _memory = [NSCache new];
        _memory.countLimit = 150;
        _memory.totalCostLimit = 32 * 1024 * 1024;
        _ioQueue = dispatch_queue_create("LCGridLayout.icon-cache", DISPATCH_QUEUE_SERIAL);
        dispatch_async(_ioQueue, ^{ LGTrimRenderedIcons(directory, 512, 64*1024*1024); });
    }
    return self;
}
- (UIImage *)imageForKey:(NSString *)key scale:(CGFloat)scale {
    NSURL *url = LGRenderedIconURL(self.directory, key);
    if (!url) return nil;
    UIImage *image = [self.memory objectForKey:key];
    if (image) return image;
    CGImageRef pixels = LGReadRenderedPNG(url);
    if (pixels) {
        image = [UIImage imageWithCGImage:pixels scale:scale orientation:UIImageOrientationUp];
        [self.memory setObject:image forKey:key cost:CGImageGetBytesPerRow(pixels)*CGImageGetHeight(pixels)];
        CGImageRelease(pixels);
        dispatch_async(self.ioQueue, ^{ [NSFileManager.defaultManager setAttributes:@{NSFileModificationDate:NSDate.date} ofItemAtPath:url.path error:nil]; });
    } else if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) {
        LGLog(@"Rendered icon cache invalid; will regenerate");
        // A successful render atomically replaces this file. An asynchronous
        // unlink could race the replacement and delete the newly written PNG.
    }
    return image;
}
- (void)storeImage:(UIImage *)image key:(NSString *)key persist:(BOOL)persist {
    NSURL *url = LGRenderedIconURL(self.directory, key);
    if (!image || !url) return;
    CGImageRef pixels = image.CGImage;
    [self.memory setObject:image forKey:key cost:pixels ? CGImageGetBytesPerRow(pixels)*CGImageGetHeight(pixels) : 1024*1024];
    if (!persist || !pixels || image.imageOrientation != UIImageOrientationUp || CGImageGetWidth(pixels) > 1024 || CGImageGetHeight(pixels) > 1024) return;
    CGImageRetain(pixels);
    // Only ImageIO encoding and plugin-owned disk IO run off-main. The host's
    // UIKit/IconServices renderer remains on the main queue, with explicit traits.
    dispatch_async(self.ioQueue, ^{
        @autoreleasepool {
            BOOL saved = LGWriteRenderedPNG(pixels, url);
            CGImageRelease(pixels);
            if (!saved) dispatch_async(dispatch_get_main_queue(), ^{ LGLog(@"Rendered icon cache write failed; memory image retained"); });
            LGTrimRenderedIcons(self.directory, 512, 64*1024*1024);
        }
    });
}
@end

// LiveContainer 3.8.x can show its own search field in the navigation area.
// Walking the window (skipping our overlay) lets us avoid stacking a second one.
static BOOL LGIsSearchField(UIView *view) {
    if ([view isKindOfClass:UISearchBar.class]) return YES;
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"SearchField"] || [name containsString:@"SearchBar"];
}
// Same walk, but collecting the views themselves so they can be hidden and later
// restored. Deliberately ignores hidden/alpha: an already suppressed bar would
// otherwise never be found again.
static void LGCollectSearchBars(UIView *view, UIView *skip, NSMutableArray<UIView *> *result) {
    if (!view || view == skip) return;
    if (LGIsSearchField(view) && view.window) {
        [result addObject:view];
        return;
    }
    for (UIView *sub in view.subviews) LGCollectSearchBars(sub, skip, result);
}
// Anything that already handles taps itself. Used to keep our guard gestures off
// the host's buttons and rows.
static BOOL LGIsControlLike(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIControl.class]) return YES;
        if ([v isKindOfClass:UITableViewCell.class] || [v isKindOfClass:UICollectionViewCell.class]) return YES;
    }
    return NO;
}
static void LGCollectSearchFields(UIView *view, UIView *skip, NSMutableArray<NSValue *> *result) {
    if (!view || view == skip || view.hidden || view.alpha < 0.01) return;
    if (LGIsSearchField(view) && view.window) {
        [result addObject:[NSValue valueWithCGRect:[view convertRect:view.bounds toView:nil]]];
        return;
    }
    for (UIView *sub in view.subviews) LGCollectSearchFields(sub, skip, result);
}

@interface LGPassView : UIView
@end
@implementation LGPassView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

// Running state. LC exposes the container owner as a URL scheme; a non-empty answer
// means some LiveContainer instance is holding that container, i.e. the guest is up.
static BOOL LGRunningGuest(NSString *container) {
    if (container.length == 0) return NO;
    Class utils = NSClassFromString(@"LCSharedUtils");
    SEL selector = NSSelectorFromString(@"getContainerUsingLCSchemeWithFolderName:");
    if (!utils || ![utils respondsToSelector:selector]) return NO;
    id owner = nil;
    @try { owner = ((id (*)(id, SEL, id))objc_msgSend)(utils, selector, container); }
    @catch (__unused NSException *e) { return NO; }
    return [owner isKindOfClass:NSString.class] && ((NSString *)owner).length > 0;
}

// Closing a running guest needs the multitask layer. Stock LC has no such call, so the
// X badge only appears where it can actually do something.
static BOOL LGCanCloseGuests(void) {
    Class multitask = NSClassFromString(@"LCOrbitMultitask");
    return multitask && [multitask respondsToSelector:NSSelectorFromString(@"closeGuest:error:")];
}
static BOOL LGCloseGuestEntry(LGEntry *entry) {
    Class multitask = NSClassFromString(@"LCOrbitMultitask");
    SEL selector = NSSelectorFromString(@"closeGuest:error:");
    if (!multitask || ![multitask respondsToSelector:selector]) return NO;
    NSDictionary *guest = @{@"path": entry.folder ?: @"",
                            @"uuid": entry.container ?: @"",
                            @"folder": entry.url.path ?: @""};
    NSError *error = nil;
    BOOL ok = NO;
    @try { ok = ((BOOL (*)(id, SEL, id, NSError **))objc_msgSend)(multitask, selector, guest, &error); }
    @catch (__unused NSException *e) { return NO; }
    if (!ok) LGLog([NSString stringWithFormat:@"Close guest refused: %@", error.localizedDescription ?: @"?"]);
    return ok;
}

// A live multitask window for this container shows up as an AppSceneViewController
// whose public dataUUID matches. Finding one means the guest is up, which is exactly
// the state where launching again crashes LiveContainer.
static UIViewController *LGSearchForSceneVC(UIView *view, Class cls, NSString *container, NSInteger depth) {
    if (!view || depth > 32) return nil;
    NSInteger hops = 0;
    for (UIResponder *r = view.nextResponder; r && hops < 16; r = r.nextResponder, hops++) {
        if (![r isKindOfClass:UIResponder.class]) break;
        if ([r isKindOfClass:cls]) {
            id uuid = [r respondsToSelector:@selector(dataUUID)] ? [r valueForKey:@"dataUUID"] : nil;
            if ([uuid isKindOfClass:NSString.class] && [uuid isEqualToString:container]) {
                return [r isKindOfClass:UIViewController.class] ? (UIViewController *)r : nil;
            }
            break;   // this chain belongs to another guest; its siblings may not
        }
    }
    for (UIView *sub in view.subviews) {
        UIViewController *found = LGSearchForSceneVC(sub, cls, container, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIViewController *LGLiveSceneForContainer(NSString *container) {
    if (container.length == 0) return nil;
    Class cls = NSClassFromString(@"AppSceneViewController");
    if (!cls) return nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            UIViewController *found = LGSearchForSceneVC(window, cls, container, 0);
            if (found) return found;
        }
    }
    return nil;
}

// Red disc with a white cross, drawn rather than borrowed from SF Symbols: the symbol's
// cross is a knockout, so it goes transparent once the ring is removed.
static UIImage *LGCloseBadgeImage(CGFloat diameter) {
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(diameter, diameter) format:format];
    return [[renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef ctx = context.CGContext;
        [UIColor.systemRedColor setFill];
        CGContextFillEllipseInRect(ctx, CGRectMake(0, 0, diameter, diameter));
        CGFloat inset = diameter * 0.29, width = MAX(1.4, diameter * 0.13);
        [UIColor.whiteColor setStroke];
        CGContextSetLineWidth(ctx, width);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextMoveToPoint(ctx, inset, inset);
        CGContextAddLineToPoint(ctx, diameter - inset, diameter - inset);
        CGContextMoveToPoint(ctx, diameter - inset, inset);
        CGContextAddLineToPoint(ctx, inset, diameter - inset);
        CGContextStrokePath(ctx);
    }] imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

// Emerald light with a breathing halo, same language as the floating-menu tweak.
static UIView *LGRunningLight(CGFloat size) {
    UIView *light = [[UIView alloc] initWithFrame:CGRectMake(0, 0, size, size)];
    light.userInteractionEnabled = NO;
    UIView *halo = [[UIView alloc] initWithFrame:CGRectInset(light.bounds, 1, 1)];
    halo.layer.cornerRadius = CGRectGetWidth(halo.bounds) * 0.5;
    halo.backgroundColor = [UIColor colorWithRed:0.16 green:0.79 blue:0.41 alpha:0.28];
    [light addSubview:halo];
    CGFloat coreSize = MAX(5, MIN(7, size * 0.5));
    UIView *core = [[UIView alloc] initWithFrame:CGRectMake((size - coreSize) * 0.5, (size - coreSize) * 0.5, coreSize, coreSize)];
    core.backgroundColor = [UIColor colorWithRed:0.19 green:0.88 blue:0.47 alpha:1];
    core.layer.cornerRadius = coreSize * 0.5;
    [light addSubview:core];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *breath = [CABasicAnimation animationWithKeyPath:@"opacity"];
        breath.fromValue = @0.18;
        breath.toValue = @0.78;
        breath.duration = 1.85;
        breath.autoreverses = YES;
        breath.repeatCount = HUGE_VALF;
        breath.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [halo.layer addAnimation:breath forKey:@"lg.running.breath"];
    }
    return light;
}

@interface LGCell : UICollectionViewCell
@property(nonatomic, strong) UIImageView *icon;
@property(nonatomic, copy) NSString *representedEntryKey;
@property(nonatomic, copy) NSString *requestedIconKey;
@property(nonatomic, copy) NSString *displayedIconKey;
@property(nonatomic, strong) UILabel *label;
@property(nonatomic, strong) UIImageView *lock;
@property(nonatomic) BOOL showName;
@property(nonatomic) BOOL locked;
@property(nonatomic, strong) UIView *runningLight;
@property(nonatomic, strong) UIButton *closeBadge;
@property(nonatomic, copy) void (^onClose)(void);
- (void)setRunning:(BOOL)running closable:(BOOL)closable;
- (void)lgShowIcon:(UIImage *)image animated:(BOOL)animated;
- (void)lgShowPlaceholder;
@end
@implementation LGCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = [UIImageView new];
        _icon.contentMode = UIViewContentModeScaleAspectFit;
        _icon.clipsToBounds = YES;
        _icon.layer.cornerCurve = kCACornerCurveContinuous;
        _label = [UILabel new];
        _label.font = [UIFont systemFontOfSize:12];
        _label.textColor = UIColor.labelColor;
        _label.textAlignment = NSTextAlignmentCenter;
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        _lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
        _lock.contentMode = UIViewContentModeCenter;
        _lock.tintColor = UIColor.whiteColor;
        _lock.backgroundColor = [UIColor colorWithWhite:0 alpha:0.62];
        _lock.layer.cornerRadius = 9;
        _lock.clipsToBounds = YES;
        _lock.hidden = YES;
        _runningLight = LGRunningLight(12);
        _runningLight.hidden = YES;
        _closeBadge = [UIButton buttonWithType:UIButtonTypeCustom];
        [_closeBadge setImage:LGCloseBadgeImage(19) forState:UIControlStateNormal];
        _closeBadge.hidden = YES;
        [_closeBadge addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:_icon];
        [self.contentView addSubview:_lock];
        [self.contentView addSubview:_runningLight];
        [self.contentView addSubview:_closeBadge];
        [self.contentView addSubview:_label];
        self.backgroundColor = UIColor.clearColor;
        self.contentView.backgroundColor = UIColor.clearColor;
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)setLocked:(BOOL)locked {
    _locked = locked;
    self.lock.hidden = !locked;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat size = LGIconSide(self.bounds.size.width, self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad,
                             [NSUserDefaults.standardUserDefaults doubleForKey:LGIconScale]);
    _icon.frame = CGRectMake((self.bounds.size.width-size)/2, 6, size, size);
    _icon.layer.cornerRadius = size * 0.2237;
    _lock.frame = CGRectMake(CGRectGetMaxX(_icon.frame)-19, CGRectGetMaxY(_icon.frame)-19, 18, 18);
    // Running light hugs the icon's bottom-right; the close X sits on the top-right so
    // the two never overlap.
    CGFloat lightSize = 12;
    _runningLight.frame = CGRectMake(CGRectGetMaxX(_icon.frame)-lightSize-1,
                                     CGRectGetMaxY(_icon.frame)-lightSize-1, lightSize, lightSize);
    CGFloat badgeSize = 24;
    _closeBadge.frame = CGRectMake(CGRectGetMaxX(_icon.frame)-badgeSize+4,
                                   CGRectGetMinY(_icon.frame)-5, badgeSize, badgeSize);
    _label.frame = CGRectMake(1, size+11, self.bounds.size.width-2, 18);
    _label.hidden = !self.showName;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.contentView.alpha = highlighted ? 0.55 : 1;
}
- (void)setRunning:(BOOL)running closable:(BOOL)closable {
    self.runningLight.hidden = !running;
    self.closeBadge.hidden = !(running && closable);
    self.accessibilityValue = running ? @"正在运行" : nil;
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.runningLight.hidden = YES;
    self.closeBadge.hidden = YES;
    self.onClose = nil;
    self.representedEntryKey = nil;
    self.requestedIconKey = nil;
    [self lgShowPlaceholder];
}
- (void)closeTapped {
    if (self.onClose) self.onClose();
}
// A cache hit is final on its first paint. Only a cache miss or a genuine
// appearance change transitions, without blanking an already correct app image.
- (void)lgShowIcon:(UIImage *)image animated:(BOOL)animated {
    if (!image || self.icon.image == image) return;
    [self.icon.layer removeAllAnimations];
    self.icon.alpha = 1;
    void (^update)(void) = ^{ self.icon.backgroundColor = UIColor.clearColor; self.icon.image = image; };
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView transitionWithView:self.icon duration:0.16 options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:update completion:nil];
    } else {
        [UIView performWithoutAnimation:update];
    }
}
- (void)lgShowPlaceholder {
    [self.icon.layer removeAllAnimations];
    self.icon.image = nil;
    self.icon.alpha = 1;
    self.icon.backgroundColor = UIColor.tertiarySystemFillColor;
    self.displayedIconKey = nil;
}
@end

#pragma mark - Settings sheet

typedef NS_ENUM(NSInteger, LGSheetAction) {
    LGSheetActionColumns4 = 0,
    LGSheetActionColumns5,
    LGSheetActionToggleNames,
    LGSheetActionToggleCompact,
    LGSheetActionChooseBackground,
    LGSheetActionRemoveBackground,
    LGSheetActionExportLog,
    LGSheetActionSwitchMode,
    LGSheetActionSwitchToGrid,
    LGSheetActionIconScale,
    LGSheetActionAppearance,
};

// Grouped card layout instead of a tall action sheet: every setting is one row
// in a rounded card, with segmented controls and switches as the input.
@interface LGSheetController : UIViewController
@property(nonatomic, copy) NSString *summary;
@property(nonatomic) NSInteger columns;
@property(nonatomic) BOOL showNames;
@property(nonatomic) BOOL compactTop;
@property(nonatomic) BOOL hasBackground;
@property(nonatomic) CGFloat iconScale;
@property(nonatomic) UIUserInterfaceStyle appearance;
@property(nonatomic, strong) UILabel *iconScaleLabel;
@property(nonatomic, strong) UILabel *hapticStatus;
// Native list mode shows a trimmed sheet: grid settings are meaningless while the
// grid is not on screen, only the switch back matters.
@property(nonatomic) BOOL nativeMode;
@property(nonatomic, copy) void (^handler)(LGSheetAction action, CGFloat value);
- (UIView *)headerView;
- (void)buildNativeBranchInRoot:(UIStackView *)root;
- (UIView *)rowWithTitle:(NSString *)title control:(UIView *)control;
- (UIView *)cardWithRows:(NSArray<UIView *> *)rows;
- (UIView *)separator;
- (UIButton *)pillButton:(NSString *)title action:(SEL)action;
- (UIView *)settingCardWithTitle:(UIView *)title control:(UIControl *)control;
@end

@interface LGGridController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchBarDelegate, PHPickerViewControllerDelegate, UIGestureRecognizerDelegate>
@property(nonatomic, strong) UIView *panel;
@property(nonatomic, strong) UIImageView *backgroundView;
@property(nonatomic, strong) UIView *dimView;
@property(nonatomic, strong) UICollectionView *collection; // current space (or global search)
@property(nonatomic, strong) UIScrollView *spacesPager;
@property(nonatomic, strong) UIPageControl *spaceControl;
@property(nonatomic, strong) NSMutableDictionary<NSString *, UICollectionView *> *spaceCollections;
@property(nonatomic, strong) NSMutableSet<NSString *> *loadedSpaces;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *spaceOffsets;
@property(nonatomic, strong) NSArray<NSDictionary *> *spaces;
@property(nonatomic, strong) NSArray<NSString *> *displaySpaceIDs;
@property(nonatomic, strong) NSDictionary<NSString *, LGEntry *> *allEntriesByKey;
@property(nonatomic, strong) NSDictionary<NSString *, NSArray<LGEntry *> *> *spaceEntries;
@property(nonatomic, copy) NSString *currentSpaceID;
@property(nonatomic) BOOL layingOutSpaces;
@property(nonatomic, strong) NSArray<NSDictionary *> *dragOriginalSpaces;
@property(nonatomic, copy) NSString *dragOriginalSpaceID;
@property(nonatomic, strong) UIView *dragSnapshot;
@property(nonatomic) CGPoint dragTouchOffset;
@property(nonatomic, strong) NSTimer *dragTimer;
@property(nonatomic) NSInteger dragEdge;
@property(nonatomic) CFTimeInterval dragEdgeSince;
@property(nonatomic) CFTimeInterval spaceAnimationUntil;
@property(nonatomic) BOOL spaceTransitioning;
@property(nonatomic) CFTimeInterval lastDragTick;
@property(nonatomic, strong) id inactiveObserver;
@property(nonatomic, strong) UISearchBar *search;
// The host draws "App" as a large title inside its navigation bar, which sits above
// our overlay. In grid mode that bar is covered, so the title is reproduced here with
// the same font and inset to keep the page visually identical.
@property(nonatomic, strong) UILabel *titleLabel;
// Native hides its search field until the list is pulled down; mirror that instead of
// parking an always-visible field above the icons.
@property(nonatomic) BOOL searchRevealed;
@property(nonatomic) CFTimeInterval searchToggleTime;
@property(nonatomic) CFTimeInterval lastRunningCheck;
// Host recognizers we already made wait for the nav guard. Without this the 0.5s
// rescan re-applied requireGestureRecognizerToFail: to the same objects and logged
// once per scan, which is what flooded the device log.
@property(nonatomic, strong) NSHashTable<UIGestureRecognizer *> *adoptedGestures;
@property(nonatomic) BOOL loggedNavAdoption;
// Single floating entry point. Tap toggles grid / native list, long press opens the
// settings sheet — one control, two gestures, both modes.
@property(nonatomic, strong) UIButton *switchButton;
@property(nonatomic, strong) NSArray<LGEntry *> *entries;
@property(nonatomic, strong) NSArray<LGEntry *> *filtered;
@property(nonatomic, strong) NSMutableSet<NSString *> *failedIcons;
@property(nonatomic, copy) NSString *lastIconContext;
@property(nonatomic) BOOL nativeMode;
@property(nonatomic) BOOL wasAway;
@property(nonatomic) CFTimeInterval awaySince;
@property(nonatomic) NSUInteger lastLoggedCount;
@property(nonatomic) BOOL hiddenUnlocked;
@property(nonatomic, strong) LAContext *unlockContext;
@property(nonatomic) NSUInteger footerTapCount;
@property(nonatomic) CFTimeInterval lastFooterTap;
@property(nonatomic) BOOL draggingCell;
@property(nonatomic) BOOL moved;
@property(nonatomic) BOOL menuShown;
@property(nonatomic) NSInteger menuToken;
@property(nonatomic, strong) UIButton *footer;
@property(nonatomic, strong) UILongPressGestureRecognizer *longPress;
@property(nonatomic, strong) NSIndexPath *pressIndexPath;
@property(nonatomic, strong) LGEntry *pressEntry;
@property(nonatomic) CGPoint pressStart;
@property(nonatomic) BOOL hadNativeTopSearch;
@property(nonatomic) CGFloat lastTopInset;
@property(nonatomic) UIEdgeInsets lastSafeInsets;
@property(nonatomic, strong) NSMutableSet<NSString *> *pendingIcons;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *iconQueue;
@property(nonatomic) BOOL iconDrainScheduled;
@property(nonatomic, strong) LGEntry *iconPickerEntry;
@property(nonatomic, strong) id nativeSearchObserver;
// LiveContainer search bars we hid in grid mode, kept for restoration.
@property(nonatomic, strong) NSHashTable<UIView *> *suppressedSearchViews;
@property(nonatomic) CFTimeInterval lastSuppressTime;
// Swallows double taps in the host navigation area, which would otherwise wake
// LiveContainer's searchable and cover the grid.
@property(nonatomic, strong) UITapGestureRecognizer *navTapGuard;
// While the grid covers the page, the native list underneath must not react to
// anything: the "expand search" state is reached through the list's own gestures
// (double tap / scroll to top), which live below our overlay and are therefore out
// of reach for a guard attached to the navigation bar.
@property(nonatomic, strong) NSHashTable<UIView *> *hostDisabledViews;
@property(nonatomic, strong) NSHashTable<UIGestureRecognizer *> *hostDisabledGestures;
@property(nonatomic, strong) NSHashTable<UIScrollView *> *hostFrozenScrollViews;
- (CGFloat)lgTopInset;
- (void)lgSyncLayout;
- (void)lgSuppressNativeSearch:(BOOL)suppress;
- (void)lgEnsureNavGuard;
- (void)scheduleNextIcon;
- (void)requestHiddenUnlock;
- (void)applyAppearance;
- (void)syncIconAppearance;
- (void)refreshVisibleIcons;
- (void)updateIconLayout;
- (BOOL)lgContainerExists:(LGEntry *)entry;
- (void)lgLaunchEntry:(LGEntry *)entry;
- (BOOL)lgLaunchViaHostAPI:(LGEntry *)entry;
- (BOOL)lgHandleRunningGuest:(LGEntry *)entry;
- (void)lgUpdateTabVisibility;
- (void)lgUpdateTabVisibilityForce:(BOOL)force;
- (NSNumber *)lgAppsTabState;
- (NSString *)lgAppsTabTitle;
- (NSNumber *)lgSelectedTabViaAccessibility:(NSString *)apps;
- (NSNumber *)lgNavTitleState:(NSString *)apps;
- (BOOL)lgViewOnScreen:(UIView *)view;
- (NSString *)lgNavLabelDump;
- (CGRect)lgNativeTitleFrame;
@property(nonatomic) CFTimeInterval lastLaunchTime;
@property(nonatomic) CFTimeInterval lastTabCheck;
@property(nonatomic) BOOL loggedLayout;
@property(nonatomic) BOOL onAppsTab;
@property(nonatomic) CFTimeInterval lastNativeTitleProbe;
@property(nonatomic) CGRect cachedNativeTitleFrame;
@property(nonatomic, strong) UIFont *cachedNativeTitleFont;
@property(nonatomic, weak) UITabBar *cachedTabBar;
- (void)lgCollapseHostSearchIfNeeded;
- (void)lgAdoptHostDoubleTaps:(UIView *)root;
- (CGFloat)lgNavButtonBottomInBar:(UIView *)bar;
- (void)lgRefreshRunningBadges;
- (void)lgCloseEntry:(LGEntry *)entry;
- (void)lgLayoutContentWithWidth:(CGFloat)w height:(CGFloat)h top:(CGFloat)top safe:(UIEdgeInsets)safe;
- (void)setSearchRevealed:(BOOL)revealed animated:(BOOL)animated;
- (void)lgUpdateSwitchButton;
- (void)toggleMode;
- (void)handleSwitchLongPress:(UILongPressGestureRecognizer *)gesture;
- (void)lgFreezeHostContent:(BOOL)freeze;
- (void)refresh;
- (void)finishSpaceDragCancelled:(BOOL)cancelled;
- (void)rebuildSpaces;
- (void)layoutSpacesAligned:(BOOL)aligned;
- (void)updateVisibleSpaces;
- (void)reloadSpaceCells;
- (NSArray<LGEntry *> *)entriesForCollection:(UICollectionView *)collection;
@end

@implementation LGGridController
- (void)loadView {
    self.view = [LGPassView new];
    self.overrideUserInterfaceStyle = LGPreferredAppearance();
    self.view.backgroundColor = UIColor.clearColor;
    self.failedIcons = [NSMutableSet new];
    self.pendingIcons = [NSMutableSet new];
    self.iconQueue = [NSMutableArray new];
    self.suppressedSearchViews = [NSHashTable weakObjectsHashTable];
    self.hostDisabledViews = [NSHashTable weakObjectsHashTable];
    self.hostDisabledGestures = [NSHashTable weakObjectsHashTable];
    self.hostFrozenScrollViews = [NSHashTable weakObjectsHashTable];
    self.adoptedGestures = [NSHashTable weakObjectsHashTable];
    self.entries = @[];
    self.filtered = @[];
    self.panel = [UIView new];
    self.panel.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.panel.accessibilityViewIsModal = YES;
    [self.view addSubview:self.panel];
    // Background layers sit at the bottom of the panel so the whole page (including
    // the strip under the tab bar) stays opaque.
    self.backgroundView = [UIImageView new];
    self.backgroundView.contentMode = UIViewContentModeScaleAspectFill;
    self.backgroundView.clipsToBounds = YES;
    self.backgroundView.hidden = YES;
    [self.panel addSubview:self.backgroundView];
    self.dimView = [UIView new];
    self.dimView.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    self.dimView.userInteractionEnabled = NO;
    self.dimView.hidden = YES;
    [self.panel addSubview:self.dimView];
    self.titleLabel = [UILabel new];
    self.titleLabel.text = @"App";
    // Use the font captured from the host's own large title in a previous session.
    // Without it the first frames draw with the UIFontMetrics-scaled fallback (39pt
    // line height) and the title visibly shrinks once the probe replaces it with the
    // host's font (37pt) — the "title shrinks a little on launch" reported on
    // 2026-11-13. Same story as the title x: measure once, keep forever.
    UIFont *savedTitleFont = nil;
    NSData *fontData = [NSUserDefaults.standardUserDefaults dataForKey:LGTitleFont];
    if (fontData) {
        savedTitleFont = [NSKeyedUnarchiver unarchivedObjectOfClass:UIFont.class fromData:fontData error:nil];
    }
    if ([savedTitleFont isKindOfClass:UIFont.class]) {
        self.titleLabel.font = savedTitleFont;
        self.titleLabel.adjustsFontForContentSizeCategory = NO;
    } else {
        // First ever launch: no measurement yet. Explicit bold, because
        // preferredFontForTextStyle does not guarantee the nav-bar weight.
        UIFont *titleBase = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
        self.titleLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleLargeTitle] scaledFontForFont:titleBase];
        self.titleLabel.adjustsFontForContentSizeCategory = YES;
    }
    self.titleLabel.textColor = UIColor.labelColor;
    [self.panel addSubview:self.titleLabel];
    self.search = [UISearchBar new];
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    self.search.placeholder = @"搜索";
    self.search.delegate = self;
    self.search.hidden = YES;   // revealed by pulling the grid down, like the host
    self.search.searchTextField.backgroundColor = UIColor.tertiarySystemFillColor;
    [self.panel addSubview:self.search];
    self.currentSpaceID = LGSessionSpaceID ?: LGHomeSpace;
    self.spaceCollections = [NSMutableDictionary new];
    self.loadedSpaces = [NSMutableSet new];
    self.spaceOffsets = [NSMutableDictionary new];
    self.spacesPager = [UIScrollView new];
    self.spacesPager.pagingEnabled = YES;
    self.spacesPager.directionalLockEnabled = YES;
    self.spacesPager.showsHorizontalScrollIndicator = NO;
    self.spacesPager.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.spacesPager.delegate = self;
    [self.panel addSubview:self.spacesPager];
    self.spaceControl = [UIPageControl new];
    self.spaceControl.pageIndicatorTintColor = UIColor.tertiaryLabelColor;
    self.spaceControl.currentPageIndicatorTintColor = UIColor.labelColor;
    self.spaceControl.accessibilityLabel = @"应用空间";
    self.spaceControl.accessibilityHint = @"主空间左右各最多两个空间；拖动图标到边缘可创建空间";
    [self.spaceControl addTarget:self action:@selector(spaceControlChanged:) forControlEvents:UIControlEventValueChanged];
    [self.panel addSubview:self.spaceControl];
    // One floating button: tap switches layout, long press opens settings. The icon
    // shows the *target* mode, so it reads as "go there".
    UIButtonConfiguration *switchConfig = [UIButtonConfiguration filledButtonConfiguration];
    switchConfig.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    self.switchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.switchButton.configuration = switchConfig;
    [self.switchButton addTarget:self action:@selector(toggleMode) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *switchPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleSwitchLongPress:)];
    switchPress.minimumPressDuration = 0.45;
    [self.switchButton addGestureRecognizer:switchPress];
    [self.view addSubview:self.switchButton];
    [self lgUpdateSwitchButton];
    self.longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    self.longPress.minimumPressDuration = 0.3;
    self.longPress.delegate = self;   // keep long press off the close badge
    [self.spacesPager addGestureRecognizer:self.longPress];
    // A control is excluded from the host's double-tap guard. Count taps ourselves
    // so slight position/timing changes do not fail UIKit's strict triple-tap recognizer.
    self.footer = [UIButton buttonWithType:UIButtonTypeCustom];
    self.footer.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.footer.titleLabel.adjustsFontForContentSizeCategory = YES;
    [self.footer setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateNormal];
    [self.footer addTarget:self action:@selector(footerTapped:) forControlEvents:UIControlEventTouchUpInside];
    self.footer.accessibilityHint = @"连续点三次解锁隐藏应用";
    self.footer.accessibilityCustomActions = @[[[UIAccessibilityCustomAction alloc] initWithName:@"解锁隐藏应用" target:self selector:@selector(accessibilityUnlockHiddenApps:)]];
    [self.panel addSubview:self.footer];
    // LiveContainer may show its own search field at the top. Mirror its text into
    // our filter so typing there actually filters the grid (the native list is hidden).
    __weak typeof(self) weakSelf = self;
    self.nativeSearchObserver = [NSNotificationCenter.defaultCenter addObserverForName:UITextFieldTextDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        [weakSelf mirrorNativeSearchText:note.object];
    }];
    self.inactiveObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        [weakSelf finishSpaceDragCancelled:YES];
    }];
    self.nativeMode = LGSessionNativeMode;
    self.cachedNativeTitleFrame = CGRectNull;   // nothing measured yet; drives the fast retry
    self.onAppsTab = YES;   // until the tab probe says otherwise
    [self applyMode];
    [self loadBackground];
    [self refresh];
}
- (CGFloat)lgTopInset {
    // Anchor on the bar's *buttons*, not on the bar's height. The bar grows by ~52pt
    // for the large title and again by ~52pt when the search field is revealed; both
    // of those are counted from the same button row, which never moves. Anything
    // derived from the total height therefore needs to know which state it is in.
    UINavigationController *nav = self.navigationController;
    if (nav && !nav.navigationBarHidden && nav.navigationBar) {
        CGFloat bottom = [self lgNavButtonBottomInBar:nav.navigationBar];
        // Native leaves ~22pt between the button row and the large title; the title
        // itself is drawn another 8pt lower, so 12 here lands on the same line.
        if (bottom > 0) return bottom + 12;
        CGFloat status = self.view.window.safeAreaInsets.top;
        if (status <= 0) status = self.view.safeAreaInsets.top;
        CGFloat row = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 50 : 44;
        return status + row;
    }
    return self.view.safeAreaInsets.top;
}

// Bottom of the lowest *non-search* control inside the navigation bar. Buttons live in
// the bar's content row and are the one thing that stays put across large-title and
// search-expanded states.
- (CGFloat)lgNavButtonBottomInBar:(UIView *)bar {
    CGFloat best = CGFLOAT_MAX;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:bar];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 300) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        NSString *name = NSStringFromClass(view.class);
        BOOL isSearch = [name rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound;
        if (!isSearch && [view isKindOfClass:UIControl.class]) {
            CGRect frame = [view convertRect:view.bounds toView:self.view];
            if (CGRectGetHeight(frame) > 8) best = MIN(best, CGRectGetMaxY(frame));
        }
        if (view.subviews.count > 0 && visited < 300) [queue addObjectsFromArray:view.subviews];
    }
    if (best == CGFLOAT_MAX) return 0;
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        LGLog([NSString stringWithFormat:@"Nav anchor: buttonsBottom=%.0f barHeight=%.0f",
               best, CGRectGetHeight([bar convertRect:bar.bounds toView:self.view])]);
    }
    return best;
}
// Navigation bar large-title collapse changes geometry without changing our
// bounds, so viewDidLayoutSubviews never fires and the header keeps its old
// offset (the big blank above the toolbar). Re-layout when that geometry moves.
- (void)lgSyncLayout {
    [self lgUpdateTabVisibility];
    // Another tab is up: the host page underneath owns the screen, and freezing or
    // restyling anything from here would hit pages that are not ours.
    if (!self.onAppsTab) return;
    if (!self.nativeMode) {
        // SwiftUI rebuilds the page (and its search bar) on tab switches; re-apply
        // the suppression, but only a couple of times per second — the walk covers
        // the whole window.
        CFTimeInterval now = CFAbsoluteTimeGetCurrent();
        if (now - self.lastSuppressTime > 0.5) {
            self.lastSuppressTime = now;
            [self lgSuppressNativeSearch:YES];
            [self lgFreezeHostContent:YES];
            [self lgCollapseHostSearchIfNeeded];
            [self lgAdoptHostDoubleTaps:self.navigationController.view];
        }
        [self lgEnsureNavGuard];
        CFTimeInterval runningNow = CFAbsoluteTimeGetCurrent();
        if (runningNow - self.lastRunningCheck > 1.0) {
            self.lastRunningCheck = runningNow;
            [self lgRefreshRunningBadges];
        }
    }
    CGFloat top = [self lgTopInset];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    BOOL hasNativeSearch = !CGRectIsEmpty([self lgTopNativeSearchFrame]);
    if (fabs(top - self.lastTopInset) > 0.5 || !UIEdgeInsetsEqualToEdgeInsets(safe, self.lastSafeInsets) ||
        hasNativeSearch != self.hadNativeTopSearch) {
        [self.view setNeedsLayout];
    }
}
- (CGRect)lgTopNativeSearchFrame {
    UIWindow *window = self.view.window;
    if (!window) return CGRectZero;
    NSMutableArray<NSValue *> *frames = [NSMutableArray new];
    LGCollectSearchFields(window.rootViewController.view, self.view, frames);
    CGRect result = CGRectZero;
    for (NSValue *value in frames) {
        CGRect inSelf = [window convertRect:value.CGRectValue toView:self.view];
        if (inSelf.size.width < 60 || inSelf.size.height < 1) continue;
        CGFloat topInWindow = [self.view convertRect:inSelf toView:nil].origin.y;
        if (topInWindow > 220) continue;  // only the search field in the top area matters
        result = CGRectIsEmpty(result) ? inSelf : CGRectUnion(result, inSelf);
    }
    return result;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // The overlay covers the whole host view (so nothing leaks through the
    // translucent tab bar); interactive content stays inside the safe area.
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat w = self.view.bounds.size.width, h = self.view.bounds.size.height;
    CGFloat top = [self lgTopInset] + 2;
    // Loose mode adds breathing room under the bar; compact sits flush.
    if (![NSUserDefaults.standardUserDefaults boolForKey:LGCompactTop]) top += 24;
    self.lastTopInset = [self lgTopInset];
    self.lastSafeInsets = safe;
    self.hadNativeTopSearch = NO;
    self.panel.frame = self.view.bounds;
    self.backgroundView.frame = self.panel.bounds;
    self.dimView.frame = self.panel.bounds;
    [self lgLayoutContentWithWidth:w height:h top:top safe:safe];
    CGFloat footerHeight = LGFooterHeight(self.footer.titleLabel.font.lineHeight);
    CGFloat footerGap = 14;
    self.footer.frame = CGRectMake(0, MAX(0, h-safe.bottom-footerHeight-footerGap), w, footerHeight);
    // The gear sits just above the tab bar. safeAreaInsets.bottom is the tab bar's
    // own inset, so clamp to its real top edge instead.
    CGFloat bottomLimit = h - safe.bottom;
    UITabBar *tabBar = self.tabBarController.tabBar;
    if (tabBar && !tabBar.hidden && tabBar.window) {
        CGRect tabFrame = [tabBar convertRect:tabBar.bounds toView:self.view];
        if (!CGRectIsEmpty(tabFrame)) bottomLimit = MIN(bottomLimit, CGRectGetMinY(tabFrame));
    }
    CGFloat buttonHeight = 44, settingsWidth = 44;
    self.switchButton.frame = CGRectMake(MAX(8, w - 16 - settingsWidth), MAX(0, bottomLimit - buttonHeight - 14), settingsWidth, buttonHeight);
    // Forced, not throttled: when the Apps tab comes back this is the first thing
    // that runs, and the panel has to be visible again in this same frame or the
    // native list paints once underneath it.
    [self lgUpdateTabVisibilityForce:YES];
    // SwiftUI re-inserts its page view when a tab returns, which can put it above the
    // overlay until the next tick; do it here so the frame is already correct.
    if (self.view.superview && self.view.superview.subviews.lastObject != self.view) {
        [self.view.superview bringSubviewToFront:self.view];
    }
    if (self.onAppsTab) {
        if (!self.nativeMode) [self lgEnsureNavGuard];
        [self lgFreezeHostContent:!self.nativeMode];
    }
    [self syncIconAppearance];
}

// First large-title label the host has on screen. Used once per session, to compare
// our hand-drawn "App" against the real one while switching layouts.
- (UILabel *)lgNativeLargeTitle {
    UIWindow *window = self.view.window;
    if (!window || !window.rootViewController) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window.rootViewController.view];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 800) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            // Never match our own "App" — it is the same size and would make the
            // alignment read its own position back.
            if ([label isDescendantOfView:self.view]) {
                continue;
            }
            if (label.font.pointSize >= 30 && label.font.pointSize <= 40 &&
                label.text.length > 0 && !label.hidden && label.alpha > 0.05) return label;
        }
        for (UIView *sub in view.subviews) if (sub != self.view) [queue addObject:sub];
    }
    return nil;
}

// Native large title frame in our own coordinates. Probed once a second rather than
// on every layout pass: it walks the whole window, and the value only changes when
// the host re-lays out. CGRectNull means "not found yet", which makes the caller fall
// back to its own default.
- (CGRect)lgNativeTitleFrame {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    // Retry fast until the first success. The first visible frame decides whether the
    // title sits on the host's 20pt or on the 16pt fallback, and a wrong first frame
    // is exactly the "title shifts a bit when switching to native" reported on
    // 2026-11-13: at mount our view has no window yet and the large title is not
    // rendered, so the probe failed and the title was drawn 4pt left of the host's.
    // After the first success the 1s cadence is plenty.
    CFTimeInterval interval = CGRectIsNull(self.cachedNativeTitleFrame) ? 0.15 : 1.0;
    if (now - self.lastNativeTitleProbe < interval) return self.cachedNativeTitleFrame;
    self.lastNativeTitleProbe = now;
    UILabel *label = [self lgNativeLargeTitle];
    if (!label) return self.cachedNativeTitleFrame;   // keep the last good reading
    self.cachedNativeTitleFrame = [label convertRect:label.bounds toView:self.view];
    if (label.font && label.font.pointSize > 0) {
        self.cachedNativeTitleFont = label.font;
        // Persist the font object too, so the next launch draws the first frame with
        // it instead of the scaled fallback (which reads one notch bigger).
        NSData *fontData = [NSKeyedArchiver archivedDataWithRootObject:label.font
                                              requiringSecureCoding:NO error:nil];
        if (fontData) [NSUserDefaults.standardUserDefaults setObject:fontData forKey:LGTitleFont];
    }
    CGFloat hostX = CGRectGetMinX(self.cachedNativeTitleFrame);
    if (hostX > 4 && hostX < 60) {
        // Persist: the next launch starts on the measured value instead of flashing
        // the fallback for a fraction of a second.
        [NSUserDefaults.standardUserDefaults setDouble:hostX forKey:LGTitleX];
    }
    return self.cachedNativeTitleFrame;
}

// One-shot dump of every label inside the host navigation bar. The large title is
// not a plain UILabel on every iOS version, so guessing its frame from a font size
// was unreliable; this prints what is actually there.
- (NSString *)lgNavLabelDump {
    UIWindow *window = self.view.window;
    if (!window) return @"(no window)";
    UINavigationBar *bar = nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 900) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if ([view isKindOfClass:UINavigationBar.class]) { bar = (UINavigationBar *)view; break; }
        for (UIView *sub in view.subviews) [queue addObject:sub];
    }
    if (!bar) return @"(no nav bar)";
    NSMutableString *out = [NSMutableString string];
    NSMutableArray<UIView *> *pending = [NSMutableArray arrayWithObject:bar];
    visited = 0;
    while (pending.count > 0 && visited < 500 && out.length < 300) {
        UIView *view = pending.firstObject;
        [pending removeObjectAtIndex:0];
        visited++;
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            if (label.text.length > 0) {
                [out appendFormat:@"\"%@\" %.0fpt %@  ", label.text, label.font.pointSize,
                 NSStringFromCGRect([label convertRect:label.bounds toView:self.view])];
            }
        }
        for (UIView *sub in view.subviews) [pending addObject:sub];
    }
    return out.length > 0 ? out : @"(no labels)";
}

// Title / search / grid frames. Split out so revealing the search field can animate
// just these three without a full layout pass.
- (void)lgLayoutContentWithWidth:(CGFloat)w height:(CGFloat)h top:(CGFloat)top safe:(UIEdgeInsets)safe {
    // Probe first (once a second), then borrow the host's font before measuring the
    // line height, so the title is the same object the native page draws.
    [self lgNativeTitleFrame];
    if (self.cachedNativeTitleFont) {
        self.titleLabel.adjustsFontForContentSizeCategory = NO;
        self.titleLabel.font = self.cachedNativeTitleFont;
    }
    CGFloat titleHeight = ceil(self.titleLabel.font.lineHeight);
    // +13 puts the title exactly on the host's 119.333; with the host's font copied
    // over, the old "2pt too low" reading no longer applies.
    CGFloat contentTop = top + 13 + titleHeight + 6;
    self.search.hidden = !self.searchRevealed;
    // The host list keeps everything on one 16pt vertical line: large title, search
    // field and row content all start there. UISearchBar adds its own inset inside
    // that frame, and the value differs between iOS versions, so take the line from
    // the text field itself instead of hard-coding what that inset is.
    CGFloat barX = 8;
    self.search.frame = CGRectMake(barX, contentTop, MAX(0, w - barX * 2), 48);
    // The title follows the host's own large title, which is the only value guaranteed
    // to match. The search field is NOT the anchor: on iOS 26 the host title sits at
    // 20pt while its search text starts at 16pt, so deriving the title x from the
    // field put it 4pt left — the "shifts right a bit on switching" symptom.
    CGFloat inset = 16;
    CGFloat savedX = [NSUserDefaults.standardUserDefaults doubleForKey:LGTitleX];
    if (savedX > 4 && savedX < 60) inset = savedX;
    CGRect hostTitle = [self lgNativeTitleFrame];
    if (!CGRectIsNull(hostTitle)) {
        CGFloat hostX = CGRectGetMinX(hostTitle);
        if (hostX > 4 && hostX < 60) inset = hostX;
    }
    self.titleLabel.frame = CGRectMake(inset, top + 13, MAX(0, w - inset * 2), titleHeight);
    CGFloat headerHeight = self.searchRevealed ? 48 : 0;
    CGFloat footerHeight = LGFooterHeight(self.footer.titleLabel.font.lineHeight);
    CGFloat footerGap = 14;
    CGRect frame = CGRectMake(0, contentTop + headerHeight, w,
        MAX(0, h - (contentTop + headerHeight) - safe.bottom - footerHeight - footerGap - 2));
    frame.size.height = MAX(0, frame.size.height - 24);
    BOOL resized = !CGSizeEqualToSize(self.spacesPager.bounds.size, frame.size);
    if (resized && self.draggingCell) [self finishSpaceDragCancelled:YES];
    self.spacesPager.frame = frame;
    self.spaceControl.frame = CGRectMake(64, CGRectGetMaxY(frame), MAX(0, w - 128), 24);
    [self layoutSpacesAligned:resized];
    // Measure once the overlay actually has a window: on the first mount it does not,
    // and the host's large title is unreachable, which is why the earlier probe said
    // "(none)". Reset on every layout switch so both states get a reading.
    if (!self.loggedLayout && self.view.window) {
        self.loggedLayout = YES;
        CGRect measured = [self lgNativeTitleFrame];
        NSString *nativeFrame = CGRectIsNull(measured) ? @"(none)" : NSStringFromCGRect(measured);
        LGLog([NSString stringWithFormat:@"Layout top=%.0f inset=%.0f search=%@ title=%@ nativeTitle=%@ grid=%@ navLabels=%@",
               top, inset, NSStringFromCGRect(self.search.frame), NSStringFromCGRect(self.titleLabel.frame),
               nativeFrame, NSStringFromCGRect(frame), [self lgNavLabelDump]]);
    }
}

- (UITabBar *)lgTabBarIn:(UIView *)root {
    if (!root) return nil;
    if ([root isKindOfClass:UITabBar.class]) return (UITabBar *)root;
    for (UIView *sub in root.subviews) {
        UITabBar *found = [self lgTabBarIn:sub];
        if (found) return found;
    }
    return nil;
}

- (NSString *)lgAppsTabTitle {
    NSBundle *bundle = LGGet(NSUserDefaults.class, @"lcMainBundle");
    return [bundle localizedStringForKey:@"lc.tabView.apps" value:@"" table:nil];
}

// LiveContainer's shell is a single SwiftUI TabView (LCTabView): all four tabs share
// one hosting container, so the overlay covers every page unless it is told which
// tab is up. A wrong guess blanks the grid, so the answer is three-valued — @YES and
// @NO only when the selected tab is actually readable, nil when it is not.
- (NSNumber *)lgAppsTabState {
    NSString *apps = [self lgAppsTabTitle];
    if (apps.length == 0) return nil;   // localization unavailable: never hide

    UITabBarController *tabs = self.tabBarController;
    if (tabs) {
        NSString *title = tabs.selectedViewController.tabBarItem.title;
        if (title.length == 0) {
            NSInteger index = tabs.selectedIndex;
            if (index >= 0 && index < (NSInteger)tabs.tabBar.items.count) {
                title = tabs.tabBar.items[index].title;
            }
        }
        if (title.length > 0) return @([title isEqualToString:apps]);
    }

    UITabBar *bar = self.cachedTabBar;
    if (!bar || !bar.window) {
        bar = [self lgTabBarIn:self.view.window];
        self.cachedTabBar = bar;
    }
    if (bar.selectedItem.title.length > 0) return @([bar.selectedItem.title isEqualToString:apps]);

    // SwiftUI's own NavigationStack still shows a real UINavigationBar; the Apps page
    // is the only one whose bar carries this title.
    NSNumber *navState = [self lgNavTitleState:apps];
    if (navState) return navState;

    // Last resort: even a self-drawn SwiftUI tab bar exposes the selected item as an
    // accessibility element carrying the selected trait.
    return [self lgSelectedTabViaAccessibility:apps];
}

- (BOOL)lgViewOnScreen:(UIView *)view {
    if (!view || !view.window) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if (v.hidden || v.alpha < 0.1) return NO;
    }
    CGRect frame = [view convertRect:view.bounds toView:view.window];
    return CGRectIntersectsRect(frame, view.window.bounds);
}

- (NSNumber *)lgNavTitleState:(NSString *)apps {
    UIWindow *window = self.view.window;
    if (!window) return nil;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    while (queue.count > 0 && visited < 900) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;
        if ([view isKindOfClass:UINavigationBar.class] && [self lgViewOnScreen:view]) {
            UINavigationBar *bar = (UINavigationBar *)view;
            NSString *title = bar.topItem.title ?: bar.items.firstObject.title;
            if (title.length > 0) return @([title isEqualToString:apps]);
        }
        for (UIView *sub in view.subviews) [queue addObject:sub];
    }
    return nil;
}

- (NSNumber *)lgSelectedTabViaAccessibility:(NSString *)apps {
    UIWindow *window = self.view.window;
    if (!window) return nil;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    while (stack.count > 0 && visited < 1200) {
        id node = stack.lastObject;
        [stack removeLastObject];
        visited++;
        NSString *label = nil;
        UIAccessibilityTraits traits = 0;
        if ([node isKindOfClass:UIView.class]) {
            UIView *view = node;
            if (view.isAccessibilityElement) {
                label = view.accessibilityLabel;
                traits = view.accessibilityTraits;
            }
            NSArray *elements = view.accessibilityElements;
            if (elements.count > 0) {
                for (id element in elements) if (element != view) [stack addObject:element];
            }
            for (UIView *sub in view.subviews) [stack addObject:sub];
        } else if ([node respondsToSelector:@selector(accessibilityLabel)] &&
                   [node respondsToSelector:@selector(accessibilityTraits)]) {
            label = [(id)node accessibilityLabel];
            traits = [(id)node accessibilityTraits];
        }
        if (label.length > 0 && (traits & UIAccessibilityTraitSelected)) {
            return @([label isEqualToString:apps]);
        }
    }
    return nil;
}

- (void)lgUpdateTabVisibility {
    [self lgUpdateTabVisibilityForce:NO];
}

- (void)lgUpdateTabVisibilityForce:(BOOL)force {
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (!force && now - self.lastTabCheck < 0.15) return;
    self.lastTabCheck = now;
    NSNumber *state = [self lgAppsTabState];
    BOOL onApps = state ? state.boolValue : YES;
    self.onAppsTab = onApps;
    // The overlay sits in the container shared by all four tabs, so on any other tab
    // it would paint the grid over that page. Hide the content and the button, but
    // keep the (transparent, hit-test-passing) view itself mounted so switching back
    // does not depend on a probe that may not be able to read the current tab.
    self.panel.hidden = self.nativeMode || !onApps;
    self.switchButton.hidden = !onApps;
    if (!onApps) { self.footerTapCount = 0; [self finishSpaceDragCancelled:YES]; }
    // The freeze pass disables every sibling of the overlay — on the shared container
    // that includes the other three tabs, which would leave them unresponsive.
    if (!onApps && !self.nativeMode) [self lgFreezeHostContent:NO];
    NSInteger current = state ? (state.boolValue ? 1 : 0) : -1;
    static NSInteger lastState = -2;
    if (current != lastState) {
        lastState = current;
        UITabBarController *tabs = self.tabBarController;
        NSString *selected = tabs.selectedViewController.tabBarItem.title ?: self.cachedTabBar.selectedItem.title;
        LGLog([NSString stringWithFormat:@"Apps tab state=%ld selected=%@ tabBar=%@ tabBarVC=%@",
               (long)current, selected.length ? selected : @"?",
               self.cachedTabBar ? NSStringFromClass(self.cachedTabBar.class) : @"nil",
               tabs ? NSStringFromClass(tabs.class) : @"nil"]);
    }
}

- (void)setSearchRevealed:(BOOL)revealed animated:(BOOL)animated {
    if (self.searchRevealed == revealed) return;
    self.searchRevealed = revealed;
    self.searchToggleTime = CFAbsoluteTimeGetCurrent();
    void (^changes)(void) = ^{
        [self lgLayoutContentWithWidth:self.view.bounds.size.width
                                height:self.view.bounds.size.height
                                   top:[self lgTopInset] + 2 +
                                       ([NSUserDefaults.standardUserDefaults boolForKey:LGCompactTop] ? 0 : 24)
                                  safe:self.view.safeAreaInsets];
    };
    if (animated) {
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut
                         animations:changes completion:nil];
    } else {
        changes();
    }
    if (!revealed) {
        self.search.text = @"";
        [self.search resignFirstResponder];
        [self filter];
    }
}

// Same behaviour as the host list: pull down past the top to reveal the field, scroll
// up again to put it away. The cooldown keeps the frame change itself from re-triggering.
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.spacesPager) {
        if (self.layingOutSpaces) return;
        [self updateVisibleSpaces];
        if (self.search.text.length || self.spacesPager.bounds.size.width <= 0) return;
        NSInteger index = MAX(0, MIN((NSInteger)self.spaces.count-1, (NSInteger)llround(scrollView.contentOffset.x / scrollView.bounds.size.width)));
        if (!self.draggingCell && self.spaces.count) {
            self.currentSpaceID = self.spaces[index][@"id"];
            LGSessionSpaceID = self.currentSpaceID;
            self.collection = self.spaceCollections[self.currentSpaceID];
        }
        self.spaceControl.currentPage = index;
        return;
    }
    if (scrollView != self.collection || self.draggingCell || self.layingOutSpaces || self.spacesPager.dragging || self.spacesPager.decelerating) return;
    if (CFAbsoluteTimeGetCurrent() - self.searchToggleTime < 0.35) return;
    CGFloat offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top;
    if (!self.searchRevealed && offset < -24) {
        [self setSearchRevealed:YES animated:YES];
    } else if (self.searchRevealed && offset > 12 && !self.search.isFirstResponder && !self.search.text.length) {
        [self setSearchRevealed:NO animated:YES];
    }
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.spacesPager) self.spaceTransitioning = NO;
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    if (scrollView == self.spacesPager) self.spaceTransitioning = NO;
}

- (void)lgUpdateSwitchButton {
    BOOL toNative = !self.nativeMode;
    UIButtonConfiguration *config = self.switchButton.configuration;
    config.image = [UIImage systemImageNamed:(toNative ? @"list.bullet" : @"square.grid.3x3.fill")];
    self.switchButton.configuration = config;   // struct: reassign to apply
    self.switchButton.accessibilityLabel = toNative ? @"切换到列表布局" : @"切换到宫格布局";
    self.switchButton.accessibilityHint = @"长按打开网格设置";
}
- (void)toggleMode {
    if (self.nativeMode) [self showGrid]; else [self showNative];
}
- (void)handleSwitchLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    LGInteractionFeedback(self.view);
    [self showSettings];
}
- (void)applyMode {
    if (self.nativeMode) [self finishSpaceDragCancelled:YES];
    self.panel.hidden = self.nativeMode || !self.onAppsTab;
    [self lgUpdateSwitchButton];
    [self lgSuppressNativeSearch:!self.nativeMode];
    [self lgFreezeHostContent:!self.nativeMode];
    if (self.nativeMode && self.navTapGuard) {
        [self.navTapGuard.view removeGestureRecognizer:self.navTapGuard];
        self.navTapGuard = nil;
    }
    LGSessionNativeMode = self.nativeMode;
    self.footerTapCount = 0;
}
- (void)updateIconLayout {
    for (UICollectionView *collection in self.spaceCollections.allValues) {
        [collection.collectionViewLayout invalidateLayout];
        [collection layoutIfNeeded];
        for (LGCell *cell in collection.visibleCells) [cell setNeedsLayout];
    }
}
- (void)applyAppearance {
    self.overrideUserInterfaceStyle = LGPreferredAppearance();
    self.presentedViewController.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    [self syncIconAppearance];
}
- (void)showNative { [self.view endEditing:YES]; self.nativeMode = YES; self.loggedLayout = NO; self.lastNativeTitleProbe = 0; [self applyMode]; }
- (void)showGrid { self.nativeMode = NO; self.loggedLayout = NO; self.lastNativeTitleProbe = 0; [self applyMode]; [self refresh]; }
- (void)refresh {
    [self.failedIcons removeAllObjects];
    [self.iconQueue removeAllObjects];
    [self.pendingIcons removeAllObjects];
    [self finishSpaceDragCancelled:YES];
    _hiddenUnlocked = LGSessionHiddenUnlocked;
    NSArray<LGEntry *> *all = LGReadApps(YES);
    NSMutableDictionary *byKey = [NSMutableDictionary new];
    NSMutableArray *keys = [NSMutableArray new], *visible = [NSMutableArray new];
    for (LGEntry *entry in all) {
        NSString *key = LGCustomizationKey(entry);
        byKey[key] = entry; [keys addObject:key];
        if (!entry.hidden || self.hiddenUnlocked) [visible addObject:entry];
    }
    self.allEntriesByKey = byKey;
    self.entries = visible;
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:LGSpaces];
    self.spaces = LGNormalizeSpaces(saved, keys);
    if (![self.spaces isEqual:saved]) [NSUserDefaults.standardUserDefaults setObject:self.spaces forKey:LGSpaces];
    // Keep the icon cache: clearing it forced every icon to be regenerated on each
    // tab switch, which is what made returning to this page stall for ~1s.
    [self filter];
    for (UICollectionView *collection in self.spaceCollections.allValues) [collection.refreshControl endRefreshing];
    // Log on change only: a rescan runs on every tab return and the line was printed
    // dozens of times a minute, burying anything useful.
    NSUInteger total = all.count + LGCountAmbiguous + LGCountDamaged;
    if (total != self.lastLoggedCount) {
        self.lastLoggedCount = total;
        LGLog([NSString stringWithFormat:@"Loaded %lu app(s); skipped hidden=%lu ambiguous=%lu damaged=%lu",
               (unsigned long)self.entries.count, (unsigned long)LGCountHidden,
               (unsigned long)LGCountAmbiguous, (unsigned long)LGCountDamaged]);
    }
}
- (void)filter {
    [self finishSpaceDragCancelled:YES];
    NSString *query = self.search.text ?: @"";
    self.filtered = [self.entries filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(LGEntry *entry, NSDictionary *bindings) {
        return query.length == 0 || [entry.name localizedCaseInsensitiveContainsString:query] ||
            [entry.originalName localizedCaseInsensitiveContainsString:query];
    }]];
    [self rebuildSpaces];
    NSString *fmt = [LGGet(NSUserDefaults.class, @"lcMainBundle") localizedStringForKey:@"lc.appList.appCounter" value:@"共 %lld 个 App" table:nil];
    if (![fmt isKindOfClass:NSString.class] || fmt.length == 0) fmt = @"共 %lld 个 App";
    NSString *counter = [NSString localizedStringWithFormat:fmt, (long long)self.filtered.count];
    [self.footer setTitle:counter forState:UIControlStateNormal];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText { [self filter]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar { [searchBar resignFirstResponder]; }
- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return [self.loadedSpaces containsObject:collectionView.accessibilityIdentifier] ? [self entriesForCollection:collectionView].count : 0;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    LGCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"App" forIndexPath:indexPath];
    LGEntry *entry = [self entriesForCollection:collectionView][indexPath.item];
    cell.transform = CGAffineTransformIdentity;
    cell.contentView.alpha = self.draggingCell && [LGCustomizationKey(entry) isEqual:LGCustomizationKey(self.pressEntry)] ? 0 : 1;
    cell.label.text = entry.name;
    cell.locked = entry.locked;
    cell.accessibilityLabel = entry.name;
    cell.showName = [NSUserDefaults.standardUserDefaults boolForKey:LGNames];
    [self configureIconForEntry:entry cell:cell];
    __weak typeof(self) weakSelf = self;
    cell.onClose = ^{ [weakSelf lgCloseEntry:entry]; };
    [cell setRunning:LGRunningGuest(entry.container) closable:LGCanCloseGuests()];
    [cell setNeedsLayout];
    return cell;
}
- (void)collectionView:(UICollectionView *)collectionView willDisplayCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath {
    // UIKit can create cells before they are visible. Resume requests that the
    // queue skipped while this cell was offscreen or had no attached traits.
    NSArray<LGEntry *> *items = [self entriesForCollection:collectionView];
    if (indexPath.item < (NSInteger)items.count) [self configureIconForEntry:items[indexPath.item] cell:(LGCell *)cell];
}
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
    NSInteger columns = [NSUserDefaults.standardUserDefaults integerForKey:LGColumns] == 5 ? 5 : 4;
    // Match sectionInset's 16pt sides: the host list starts its rows on the same line.
    CGFloat width = floor(MAX(0, collectionView.bounds.size.width - 32) / columns);
    CGFloat side = LGIconSide(width, self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad,
                             [NSUserDefaults.standardUserDefaults doubleForKey:LGIconScale]);
    return CGSizeMake(width, side + ([NSUserDefaults.standardUserDefaults boolForKey:LGNames] ? 32 : 14));
}
- (UIUserInterfaceStyle)iconStyle {
    UIWindow *window = self.viewIfLoaded.window;
    if (!window) return UIUserInterfaceStyleUnspecified;
    return LGResolvedIconStyle(LGPreferredAppearance(), self.traitCollection.userInterfaceStyle, window.traitCollection.userInterfaceStyle);
}
- (NSString *)iconRenderingContext {
    UIUserInterfaceStyle style = [self iconStyle];
    CGFloat scale = self.viewIfLoaded.window.screen.scale;
    if (style == UIUserInterfaceStyleUnspecified || scale <= 0) return nil;
    static NSString *environment;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *host = LGGet(NSUserDefaults.class, @"lcMainBundle");
        environment = LGIconDigest(@[NSProcessInfo.processInfo.operatingSystemVersionString,
            LGDetectedVersion ?: @"", host.infoDictionary[@"CFBundleVersion"] ?: @"", LGIconFileStamp(host.executableURL)]);
    });
    return LGIconDigest(@[environment ?: @"", @(style), @(scale), @(UIScreen.mainScreen.scale),
        @(self.traitCollection.userInterfaceIdiom), @(self.traitCollection.displayGamut), @(self.traitCollection.accessibilityContrast)]);
}
- (NSString *)iconKeyForEntry:(LGEntry *)entry {
    NSString *context = [self iconRenderingContext];
    if (!context || !entry) return nil; // Wait for attached, resolved traits; never assume light.
    if (!entry.iconRevision) entry.iconRevision = LGIconResourceRevision(entry.url, entry.iconMetadata);
    id filename = LGCustomization(entry)[@"icon"];
    NSURL *custom = LGCustomIconURL(filename);
    NSString *customRevision = custom ? LGIconDigest(@[filename, LGIconFileStamp(custom)]) : @"";
    return LGRenderedIconKey(LGCustomizationKey(entry), entry.iconRevision, [self iconStyle], self.view.window.screen.scale, customRevision, context);
}
- (void)configureIconForEntry:(LGEntry *)entry cell:(LGCell *)cell {
    NSString *identity = LGCustomizationKey(entry);
    if (![cell.representedEntryKey isEqual:identity]) {
        [cell lgShowPlaceholder];
        cell.representedEntryKey = identity;
    }
    NSString *key = [self iconKeyForEntry:entry];
    cell.requestedIconKey = key;
    if (!key || (LGIconRequestMatches(key, cell.displayedIconKey) && cell.icon.image)) return;
    LGRenderedIconCache *cache = LGRenderedIconCache.shared;
    UIImage *image = [cache imageForKey:key scale:self.view.window.screen.scale];
    if (!image) {
        NSURL *custom = LGCustomIconURL(LGCustomization(entry)[@"icon"]);
        if (custom) {
            image = [UIImage imageWithContentsOfFile:custom.path];
            if (image) [cache storeImage:image key:key persist:NO]; // Original custom PNG is already durable.
        }
    }
    if (image) {
        BOOL changingExisting = cell.icon.image != nil && cell.displayedIconKey != nil;
        [cell lgShowIcon:image animated:changingExisting];
        cell.displayedIconKey = key;
    } else {
        // Keep an existing final image of this app during a real appearance change.
        // A newly bound cell stays neutral; never flash an unrelated/raw bundle PNG.
        [self requestIconForEntry:entry key:key];
    }
}
- (void)refreshVisibleIcons {
    for (UICollectionView *collection in self.spaceCollections.allValues) {
        NSArray *items = [self entriesForCollection:collection];
        for (NSIndexPath *path in collection.indexPathsForVisibleItems) {
            if (path.item >= (NSInteger)items.count) continue;
            LGCell *cell = (LGCell *)[collection cellForItemAtIndexPath:path];
            if (cell) [self configureIconForEntry:items[path.item] cell:cell];
        }
    }
}
- (void)syncIconAppearance {
    NSString *context = [self iconRenderingContext];
    if (!context || [context isEqual:self.lastIconContext]) return;
    self.lastIconContext = context;
    [self.iconQueue removeAllObjects];
    [self.pendingIcons removeAllObjects];
    [self refreshVisibleIcons];
}
- (BOOL)hasVisibleIconRequest:(NSString *)key {
    for (UICollectionView *collection in self.spaceCollections.allValues) {
        for (LGCell *cell in collection.visibleCells) if (LGIconRequestMatches(key, cell.requestedIconKey)) return YES;
    }
    return NO;
}
- (void)requestIconForEntry:(LGEntry *)entry key:(NSString *)key {
    if (!key || [self.pendingIcons containsObject:key] || [self.failedIcons containsObject:key]) return;
    [self.pendingIcons addObject:key];
    [self.iconQueue addObject:@{@"entry":entry, @"key":key}];
    [self scheduleNextIcon];
}
- (void)scheduleNextIcon {
    if (self.iconDrainScheduled || self.iconQueue.count == 0) return;
    self.iconDrainScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.016 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LGGridController *grid = weakSelf;
        if (!grid) return;
        NSDictionary *request = grid.iconQueue.firstObject;
        if (request) {
            [grid.iconQueue removeObjectAtIndex:0];
            [grid generateIconForEntry:request[@"entry"] key:request[@"key"]];
        }
        grid.iconDrainScheduled = NO;
        [grid scheduleNextIcon];
    });
}
- (void)generateIconForEntry:(LGEntry *)queuedEntry key:(NSString *)key {
    [self.pendingIcons removeObject:key];
    if (self.nativeMode || !self.onAppsTab || ![self hasVisibleIconRequest:key]) return;
    LGEntry *entry = self.allEntriesByKey[LGCustomizationKey(queuedEntry)];
    if (!entry || !LGIconRequestMatches(key, [self iconKeyForEntry:entry])) return;
    // A refresh may replace LGEntry while requests are queued; consult the current
    // inventory and recheck file metadata before using the host renderer.
    NSDictionary *info = LGPlist([entry.url URLByAppendingPathComponent:@"Info.plist"]);
    if (!info) return;
    entry.iconMetadata = LGIconMetadata(info);
    entry.iconRevision = LGIconResourceRevision(entry.url, entry.iconMetadata);
    if (!LGIconRequestMatches(key, [self iconKeyForEntry:entry])) { [self refreshVisibleIcons]; return; }
    LGRenderedIconCache *cache = LGRenderedIconCache.shared;
    UIImage *icon = [cache imageForKey:key scale:self.view.window.screen.scale];
    if (!icon) {
        SEL selector = NSSelectorFromString(@"generateIconForBundleURL:style:hasBorder:");
        __block UIImage *rendered = nil;
        UIUserInterfaceStyle style = [self iconStyle];
        UITraitCollection *traits = [UITraitCollection traitCollectionWithTraitsFromCollections:@[
            self.traitCollection, [UITraitCollection traitCollectionWithUserInterfaceStyle:style]]];
        @try {
            [traits performAsCurrentTraitCollection:^{
                if ([UIImage.class respondsToSelector:selector]) rendered = ((id (*)(id, SEL, id, NSInteger, BOOL))objc_msgSend)(UIImage.class, selector, entry.url, style == UIUserInterfaceStyleDark ? 1 : 0, NO);
            }];
        } @catch (__unused NSException *e) { LGLog(@"Host icon rendering threw; retaining current image/placeholder"); }
        icon = rendered;
        if (!icon) {
            [self.failedIcons addObject:key];
            LGLog(@"Final icon unavailable; retry on refresh (no raw PNG substitution)");
            return;
        }
        if (!LGIconRequestMatches(key, [self iconKeyForEntry:entry])) return;
        [cache storeImage:icon key:key persist:YES];
    }
    for (UICollectionView *collection in self.spaceCollections.allValues) {
        for (LGCell *cell in collection.visibleCells) {
            if (!LGIconRequestMatches(key, cell.requestedIconKey) || ![cell.representedEntryKey isEqual:LGCustomizationKey(entry)]) continue;
            if (!LGIconRequestMatches(key, cell.displayedIconKey)) [cell lgShowIcon:icon animated:YES];
            cell.displayedIconKey = key;
        }
    }
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *items = [self entriesForCollection:collectionView];
    if (self.draggingCell || indexPath.item >= (NSInteger)items.count) return;
    LGEntry *entry = items[indexPath.item];
    // Hidden entries are shown only after unlocking, so they must stay launchable;
    // only damaged metadata (or a stale hidden entry) is dropped here.
    LGEntryState state = LGEntryStateFor(entry.url);
    if (state == LGEntryStateDamaged || (state == LGEntryStateHidden && !self.hiddenUnlocked)) {
        [self refresh];
        return;
    }
    if (entry.container.length > 0 && ![self lgContainerExists:entry]) {
        // LiveContainer's own list fails on this app too ("未能打开文件…"): the
        // LCDataUUID points at a data container that is no longer on disk. Say so
        // instead of letting the host throw a bare filename at the user.
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法启动"
                                                                       message:[NSString stringWithFormat:
            @"这个应用的数据容器“%@”在 LiveContainer 里已不存在。\n\nLiveContainer 的原生列表点它也会报同样的错，所以不是网格的问题。请在 LC 里给它重建容器，或重新导入这个 app。\n\n仍可点「仍然尝试」，但通常会失败。",
            entry.container]
                                                            preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"仍然尝试" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf lgLaunchEntry:entry];
        }]];
        [self presentAlert:alert retries:0];
        return;
    }
    [self lgLaunchEntry:entry];
}

// Container folders live next to the app: private list under Documents/Data/
// Application, shared list under the app group. If neither has the folder, the
// record is stale.
- (BOOL)lgContainerExists:(LGEntry *)entry {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *docs = [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
    NSMutableArray<NSURL *> *roots = [NSMutableArray arrayWithObject:
        [[docs URLByAppendingPathComponent:@"Data/Application"] URLByAppendingPathComponent:entry.container]];
    NSURL *group = LGGet(NSClassFromString(@"LCSharedUtils"), @"appGroupPath");
    if (!group) group = [fm containerURLForSecurityApplicationGroupIdentifier:@"group.com.SideStore.SideStore"];
    if (group) {
        [roots addObject:[[[group URLByAppendingPathComponent:@"LiveContainer"]
                           URLByAppendingPathComponent:@"Data/Application"]
                          URLByAppendingPathComponent:entry.container]];
    }
    for (NSURL *url in roots) {
        BOOL directory = NO;
        if ([fm fileExistsAtPath:url.path isDirectory:&directory] && directory) return YES;
    }
    return NO;
}

// LiveContainer picks the launch route per app: a multitask window when that app (or
// the global default) asks for it, a classic restart into the guest otherwise.
// Mirrors LCAppModel.shouldLaunchInMultitaskMode, so the grid does not silently
// disable a setting the user turned on.
// LCUtils reads `selected` / `selectedContainer` and removes them again, so they
// must be written immediately before the call. NO means the entry point is missing
// and the caller should fall back to the classic URL launch.
// YES means a running guest was found: the caller must not start anything. The
// window is raised with public API only (activating an existing session cannot
// create a scene), and if that is not possible the user is told instead.
- (BOOL)lgHandleRunningGuest:(LGEntry *)entry {
    NSString *container = entry.container;
    if (container.length == 0) return NO;

    NSString *source = nil;
    // ① The floating-menu tweak tracks the windows it manages, so ask it first.
    Class orbit = NSClassFromString(@"LCOrbitMultitask");
    SEL orbitRunning = NSSelectorFromString(@"isRunningGuest:");
    if (orbit && [orbit respondsToSelector:orbitRunning]) {
        NSDictionary *guest = @{@"path": entry.folder ?: @"",
                                @"uuid": container,
                                @"folder": entry.url.path ?: @""};
        BOOL running = NO;
        @try { running = ((BOOL (*)(id, SEL, id))objc_msgSend)(orbit, orbitRunning, guest); }
        @catch (__unused NSException *e) { running = NO; }
        if (running) source = @"orbit";
    }
    // ② LiveContainer's own container lock — the same check the floating menu runs
    //    before it launches anything.
    if (!source && LGRunningGuest(container)) source = @"container-lock";
    // ③ Look for the live scene itself, which needs no lock file and no tweak.
    UIViewController *sceneVC = LGLiveSceneForContainer(container);
    if (!source && !sceneVC) return NO;
    if (!source) source = @"scene";

    LGLog([NSString stringWithFormat:@"Guest already running (detected by %@); refusing to launch again (container=%@)",
           source, container]);

    BOOL raised = NO;
    // Raise, attempt 1: the floating-menu tweak's own activation. It injects
    // orbit_activate onto the window objects (LCOrbitMultitaskUI.m:864) and uses
    // exactly this loop when the user taps a running app in its own UI, so it is the
    // one raise path proven to work on this setup. beta20's requestSceneSessionActivation
    // silently no-ops for an already-connected scene, which read as "no response".
    Class orbitRaise = NSClassFromString(@"LCOrbitMultitask");
    SEL windowsSel = NSSelectorFromString(@"windows");
    if (orbitRaise && [orbitRaise respondsToSelector:windowsSel]) {
        NSArray *taskWindows = nil;
        @try { taskWindows = ((NSArray *(*)(id, SEL))objc_msgSend)(orbitRaise, windowsSel); }
        @catch (__unused NSException *e) { taskWindows = nil; }
        SEL appScene = NSSelectorFromString(@"appSceneVC");
        SEL activate = NSSelectorFromString(@"orbit_activate");
        for (id window in taskWindows) {
            if (![window respondsToSelector:appScene]) continue;
            id scene = nil;
            @try { scene = ((id (*)(id, SEL))objc_msgSend)(window, appScene); }
            @catch (__unused NSException *e) { scene = nil; }
            id uuid = [scene respondsToSelector:@selector(dataUUID)] ? [scene valueForKey:@"dataUUID"] : nil;
            if (![uuid isKindOfClass:NSString.class] || ![uuid isEqualToString:container]) continue;
            if ([window respondsToSelector:activate]) {
                @try {
                    ((void (*)(id, SEL))objc_msgSend)(window, activate);
                    raised = YES;
                    LGLog(@"Raised the running guest via LCOrbitMultitask orbit_activate");
                } @catch (__unused NSException *e) { raised = NO; }
            }
            break;
        }
    }
    // Raise, attempt 2: activate the existing session through public API. This cannot
    // create a scene, but UIKit may simply ignore it for a connected one.
    if (!raised) {
        UISceneSession *session = sceneVC.view.window.windowScene.session;
        if (session) {
            @try {
                [UIApplication.sharedApplication requestSceneSessionActivation:session
                                                                 userActivity:nil
                                                                     options:nil
                                                               errorHandler:nil];
                raised = YES;
            } @catch (__unused NSException *e) { raised = NO; }
        }
    }
    if (!raised) {
        [self showError:[NSString stringWithFormat:
            @"「%@」正在运行。\n请切换到它的窗口，或先在微珠里关闭它。",
            entry.name ?: entry.folder]];
    }
    return YES;
}

// Last-resort fallback when the system refuses openURL. This is the host private
// entry: LCSharedUtils parses the same launch URL, then uses LSApplicationWorkspace
// to relaunch LiveContainer itself (and SIGKILLs the current process), so the guest
// starts from a fresh launch. It does NOT create a data container and does not go
// through runApp — never use it as the primary path, only when the native URL is
// rejected.
- (BOOL)lgLaunchViaHostAPI:(LGEntry *)entry {
    Class utils = NSClassFromString(@"LCSharedUtils");
    SEL direct = NSSelectorFromString(@"launchToGuestAppWithURL:");
    if (!utils || ![utils respondsToSelector:direct]) return NO;
    NSString *scheme = LGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme") ?: @"livecontainer";
    NSURLComponents *components = [NSURLComponents new];
    components.scheme = scheme;
    components.host = @"livecontainer-launch";
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithObject:
        [NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    if (entry.container.length > 0) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"container-folder-name" value:entry.container]];
    }
    components.queryItems = items;
    NSURL *url = components.URL;
    if (!url) return NO;
    BOOL accepted = NO;
    @try {
        accepted = ((BOOL (*)(id, SEL, NSURL *))objc_msgSend)(utils, direct, url);
    } @catch (__unused NSException *e) {
        accepted = NO;
    }
    LGLog(accepted ? @"Host private launch API accepted (LiveContainer will relaunch)"
                   : @"Host private launch API refused");
    return accepted;
}

- (void)lgLaunchEntry:(LGEntry *)entry {
    // Never start a guest that is already running: the new scene makes
    // AppSceneViewController.setUpAppPresenter resolve an invalid pid and
    // +[FBSSceneClientIdentity identityForProcessIdentity:] traps (EXC_BREAKPOINT,
    // 2026-11-13 crash reports). This blocks every launch path alike, which is what
    // stock LC does too (it reports the container as in use).
    if ([self lgHandleRunningGuest:entry]) return;
    // Double taps arrive twice; one in-flight launch per second is enough.
    CFTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (now - self.lastLaunchTime < 1.0) return;
    self.lastLaunchTime = now;
    [self.view endEditing:YES];

    // Single source of truth: open the app with its own launch URL and let LC's
    // native flow (onOpenURL -> dispatchURL -> LCAppModel.runApp) do everything.
    // runApp creates the data container for first launches (UUID + plist) and then
    // picks multitask vs classic from the app setting and LCLaunchInMultitaskMode,
    // so the grid no longer re-implements any of that. Calling
    // launchMultitaskGuestApp: directly skipped container creation: a brand-new app
    // passed a nil dataUUID into AppSceneViewController and crashed with
    // "attempt to insert nil object from objects[2]".
    NSString *scheme = LGGet(NSClassFromString(@"LCUtils"), @"appUrlScheme");
    if (![scheme isKindOfClass:NSString.class] || scheme.length == 0) {
        LGLog(@"No native URL scheme; trying the host private API");
        if ([self lgLaunchViaHostAPI:entry]) return;
        [self showError:@"LiveContainer 没有提供启动用的 URL scheme，无法从这个网格启动应用。请改用原生列表。"];
        return;
    }
    NSURLComponents *components = [NSURLComponents new];
    components.scheme = scheme;
    components.host = @"livecontainer-launch";
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray arrayWithObject:
        [NSURLQueryItem queryItemWithName:@"bundle-name" value:entry.folder]];
    if (entry.container.length > 0) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"container-folder-name" value:entry.container]];
    }
    components.queryItems = items;
    NSURL *url = components.URL;
    if (!url) return;
    LGLog([NSString stringWithFormat:@"Launching %@ via native URL (container=%@)",
           entry.folder, entry.container ?: @"(auto)"]);
    __weak typeof(self) weakSelf = self;
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL success) {
        LGLog(success ? @"Native launch URL accepted" : @"Native launch URL rejected");
        if (success) return;
        // Rare: the system refused the URL. The private host entry still starts the
        // guest (it relaunches LiveContainer through LSApplicationWorkspace), but it
        // bypasses container creation, so it stays a fallback only.
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([weakSelf lgLaunchViaHostAPI:entry]) return;
            [weakSelf showError:@"系统拒绝了启动请求。请改用原生列表，并查看 LCGridLayout.log。"];
        });
    }];
}

// Poll the host for container ownership once a second; only visible cells are touched,
// so the cost stays flat with the library size.
- (void)lgRefreshRunningBadges {
    BOOL closable = LGCanCloseGuests();
    for (NSIndexPath *indexPath in self.collection.indexPathsForVisibleItems) {
        NSArray *items = [self entriesForCollection:self.collection];
        if (indexPath.item >= (NSInteger)items.count) continue;
        LGEntry *entry = items[indexPath.item];
        LGCell *cell = (LGCell *)[self.collection cellForItemAtIndexPath:indexPath];
        if (!cell) continue;
        [cell setRunning:LGRunningGuest(entry.container) closable:closable];
    }
}

- (void)lgCloseEntry:(LGEntry *)entry {
    if (!LGCloseGuestEntry(entry)) {
        [self showError:@"当前 LiveContainer 不支持从网格结束正在运行的应用。请在 LC 的多任务界面里关闭它。"];
        return;
    }
    LGLog([NSString stringWithFormat:@"Closed running guest %@", entry.folder]);
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf lgRefreshRunningBadges];
    });
}

- (void)showError:(NSString *)message {
    if (self.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"无法启动" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:0];
}
- (void)loadBackground {
    UIImage *image = [UIImage imageWithContentsOfFile:LGBackgroundPath()];
    self.backgroundView.image = image;
    self.backgroundView.hidden = image == nil;
    self.dimView.hidden = image == nil;
    self.panel.backgroundColor = image ? UIColor.clearColor : UIColor.systemGroupedBackgroundColor;
}
- (void)chooseBackground {
    [self chooseImageForEntry:nil retries:3];
}
- (void)chooseImageForEntry:(LGEntry *)entry retries:(NSInteger)retries {
    // Called from the settings action sheet as well: let it finish dismissing first.
    if (self.presentedViewController) {
        if (retries <= 0) { LGLog(@"Image picker postponed: another sheet is still presented"); return; }
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf chooseImageForEntry:entry retries:retries - 1];
        });
        return;
    }
    PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
    config.filter = [PHPickerFilter imagesFilter];
    config.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
    picker.delegate = self;
    picker.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    self.iconPickerEntry = entry;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    LGEntry *entry = self.iconPickerEntry;
    self.iconPickerEntry = nil;
    __weak typeof(self) weakSelf = self;
    [picker dismissViewControllerAnimated:YES completion:^{
        if (results.count == 0) return;
        NSItemProvider *provider = results.firstObject.itemProvider;
        if (![provider canLoadObjectOfClass:UIImage.class]) {
            [weakSelf showAlertTitle:@"无法读取图片" message:@"请换一张图片重试。"];
            return;
        }
        [provider loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> object, NSError *error) {
            UIImage *image = [object isKindOfClass:UIImage.class] ? (UIImage *)object : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!image || image.size.width <= 0 || image.size.height <= 0) {
                    LGLog(@"Selected image could not be loaded");
                    [weakSelf showAlertTitle:@"无法读取图片" message:@"图片可能尚未下载完成，请重试或换一张图片。"];
                } else if (entry) {
                    [weakSelf saveCustomIcon:image forEntry:entry];
                } else {
                    [weakSelf applyBackground:image];
                }
            });
        }];
    }];
}
- (void)saveCustomIcon:(UIImage *)image forEntry:(LGEntry *)entry {
    // Center crop into a bounded 512px PNG; scale=1 prevents 3x devices storing 1536px.
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = 1;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(512, 512) format:format];
    CGFloat scale = MAX(512 / image.size.width, 512 / image.size.height);
    CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
    UIImage *square = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake((512-size.width)/2, (512-size.height)/2, size.width, size.height)];
    }];
    NSString *filename = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"png"];
    NSURL *url = LGCustomIconURL(filename);
    NSError *error = nil;
    NSData *data = UIImagePNGRepresentation(square);
    if (!data || ![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![data writeToURL:url options:NSDataWritingAtomic error:&error]) {
        LGLog(@"Custom icon write failed");
        [self showAlertTitle:@"图标保存失败" message:@"请确认设备有足够空间后重试，原图标未改变。"];
        return;
    }
    NSMutableDictionary *custom = [LGCustomization(entry) mutableCopy];
    id old = custom[@"icon"];
    custom[@"icon"] = filename;
    LGSaveCustomization(entry, custom);
    LGRemoveCustomIcon(old);
    [self reloadSpaceCells];
    [self customizationDidChange];
    LGLog(@"Custom icon saved");
}
- (void)renameEntry:(LGEntry *)entry {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"修改应用名称" message:@"同步网格和原生列表；网格搜索仍可使用原名称。" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = entry.name;
        field.placeholder = entry.originalName;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!LGValidCustomName(name)) {
            [weakSelf showAlertTitle:@"名称未保存" message:@"请输入 1–80 个字符的单行名称。为兼容原生 JIT 启动，名称不能包含 &、#、%、? 或 =。"];
            return;
        }
        NSMutableDictionary *custom = [LGCustomization(entry) mutableCopy];
        if ([name isEqualToString:entry.originalName]) [custom removeObjectForKey:@"name"];
        else custom[@"name"] = name;
        LGSaveCustomization(entry, custom);
        [weakSelf refresh];
        [weakSelf customizationDidChange];
        LGLog(@"Custom name saved");
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}
- (void)resetCustomization:(NSString *)field forEntry:(LGEntry *)entry {
    NSMutableDictionary *custom = [LGCustomization(entry) mutableCopy];
    id old = custom[field];
    [custom removeObjectForKey:field];
    LGSaveCustomization(entry, custom);
    if ([field isEqualToString:@"icon"]) LGRemoveCustomIcon(old);
    [self refresh];
    [self customizationDidChange];
    LGLog(@"Customization reset");
}
- (void)customizationDidChange {
    static BOOL explainedRefresh;
    [LGNativeIcons removeAllObjects];
    if (explainedRefresh) return;
    explainedRefresh = YES;
    [self showAlertTitle:LGNativeHooksInstalled ? @"已更新" : @"已更新网格"
                 message:LGNativeHooksInstalled ? @"网格已更新。原生列表可能仍显示旧缓存，请完全退出并重新打开 LiveContainer。停用插件后将显示原名称和图标。" : @"当前 LiveContainer 接口不兼容，原生列表保持原样。详情可导出调试日志查看。"];
}
- (void)applyBackground:(UIImage *)image {
    // Cap the stored file so decoding stays cheap on launch.
    CGFloat maxSide = 2200;
    CGSize size = image.size;
    CGFloat ratio = MIN(1, maxSide / MAX(size.width, size.height));
    if (ratio < 1) {
        CGSize target = CGSizeMake(round(size.width * ratio), round(size.height * ratio));
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:target];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [image drawInRect:CGRectMake(0, 0, target.width, target.height)];
        }];
    }
    NSData *data = UIImageJPEGRepresentation(image, 0.9);
    if (!data || ![data writeToFile:LGBackgroundPath() atomically:YES]) {
        [self showError:@"背景图片保存失败，请重试。"];
        return;
    }
    [self loadBackground];
    LGLog(@"Background image updated");
}
- (void)removeBackground {
    [NSFileManager.defaultManager removeItemAtPath:LGBackgroundPath() error:nil];
    [self loadBackground];
}
- (void)exportLog {
    if (self.presentedViewController) return;
    NSURL *url = [NSURL fileURLWithPath:LGLogPath()];
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
        [self showError:@"还没有日志文件：插件可能没有被加载。"];
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.switchButton;
    share.popoverPresentationController.sourceRect = self.switchButton.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

#pragma mark - Spaces

- (NSArray<LGEntry *> *)entriesForCollection:(UICollectionView *)collection {
    return self.spaceEntries[collection.accessibilityIdentifier] ?: @[];
}
- (UICollectionView *)newSpaceCollection:(NSString *)spaceID {
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 0;
    layout.minimumLineSpacing = 16;
    layout.sectionInset = UIEdgeInsetsMake(10, 16, 28, 16);
    UICollectionView *collection = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    collection.accessibilityIdentifier = spaceID;
    collection.backgroundColor = UIColor.clearColor;
    collection.alwaysBounceVertical = YES;
    collection.directionalLockEnabled = YES;
    collection.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    collection.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    collection.dataSource = self;
    collection.delegate = self;
    [collection registerClass:LGCell.class forCellWithReuseIdentifier:@"App"];
    UIRefreshControl *refresh = [UIRefreshControl new];
    [refresh addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    collection.refreshControl = refresh;
    UILabel *empty = [UILabel new];
    empty.text = @"此空间暂无可显示的应用";
    empty.numberOfLines = 0;
    empty.textColor = UIColor.secondaryLabelColor;
    empty.textAlignment = NSTextAlignmentCenter;
    collection.backgroundView = empty;
    [self.spacesPager addSubview:collection];
    return collection;
}
- (void)rebuildSpaces {
    NSMutableDictionary *byKey = [NSMutableDictionary new], *pageEntries = [NSMutableDictionary new];
    for (LGEntry *entry in self.entries) byKey[LGCustomizationKey(entry)] = entry;
    for (NSDictionary *space in self.spaces) {
        NSMutableArray *items = [NSMutableArray new];
        for (NSString *key in space[@"apps"]) if (byKey[key]) [items addObject:byKey[key]];
        pageEntries[space[@"id"]] = items;
    }
    pageEntries[@"search"] = self.filtered ?: @[];
    self.spaceEntries = pageEntries;
    self.displaySpaceIDs = self.search.text.length ? @[@"search"] : [self.spaces valueForKey:@"id"];
    for (NSString *key in self.spaceCollections.allKeys) {
        if (![self.displaySpaceIDs containsObject:key]) {
            if ([self.loadedSpaces containsObject:key]) self.spaceOffsets[key] = @(MAX(0, self.spaceCollections[key].contentOffset.y));
            [self.spaceCollections[key] removeFromSuperview];
            [self.spaceCollections removeObjectForKey:key];
            [self.loadedSpaces removeObject:key];
        }
    }
    NSMutableSet *retainedOffsets = [NSMutableSet setWithArray:[self.spaces valueForKey:@"id"]];
    [retainedOffsets addObject:@"search"];
    for (NSString *key in self.spaceOffsets.allKeys) if (![retainedOffsets containsObject:key]) [self.spaceOffsets removeObjectForKey:key];
    for (NSString *key in self.displaySpaceIDs) {
        if (!self.spaceCollections[key]) self.spaceCollections[key] = [self newSpaceCollection:key];
        self.spaceCollections[key].scrollEnabled = !self.draggingCell;
    }
    if (LGSpaceIndex(self.spaces, self.currentSpaceID) == NSNotFound) self.currentSpaceID = LGHomeSpace;
    LGSessionSpaceID = self.currentSpaceID;
    self.collection = self.spaceCollections[self.search.text.length ? @"search" : self.currentSpaceID];
    self.spacesPager.scrollEnabled = !self.draggingCell && !self.search.text.length && self.spaces.count > 1;
    self.spaceControl.hidden = self.search.text.length > 0;
    self.spaceControl.enabled = !self.draggingCell;
    self.spaceControl.numberOfPages = self.spaces.count;
    for (NSUInteger i = 0; i < self.spaces.count; i++) {
        BOOL home = [self.spaces[i][@"id"] isEqual:LGHomeSpace];
        [self.spaceControl setIndicatorImage:home ? [UIImage systemImageNamed:@"house.fill"] : nil forPage:i];
    }
    self.spaceControl.currentPage = LGSpaceIndex(self.spaces, self.currentSpaceID);
    // Publish item counts before changing frames/offsets can ask UIKit for cells.
    [self reloadSpaceCells];
    [self layoutSpacesAligned:YES];
}
- (void)layoutSpacesAligned:(BOOL)aligned {
    if (self.layingOutSpaces) return;
    self.layingOutSpaces = YES;
    CGSize size = self.spacesPager.bounds.size;
    for (NSUInteger i = 0; i < self.displaySpaceIDs.count; i++) {
        UICollectionView *collection = self.spaceCollections[self.displaySpaceIDs[i]];
        BOOL resized = !CGSizeEqualToSize(collection.bounds.size, size);
        collection.frame = CGRectMake(i * size.width, 0, size.width, size.height);
        if (resized) [collection.collectionViewLayout invalidateLayout];
    }
    self.spacesPager.contentSize = CGSizeMake(size.width * self.displaySpaceIDs.count, size.height);
    if (aligned) {
        self.spaceTransitioning = NO;
        NSUInteger index = self.search.text.length ? 0 : LGSpaceIndex(self.spaces, self.currentSpaceID);
        [self.spacesPager setContentOffset:CGPointMake((index == NSNotFound ? 0 : index) * size.width, 0) animated:NO];
    }
    self.layingOutSpaces = NO;
    [self updateVisibleSpaces];
}
- (void)updateVisibleSpaces {
    // Off-screen collections expose zero cells. A saved five-page arrangement must
    // not decode five screens of icons during the first frame.
    for (NSString *key in self.displaySpaceIDs) {
        UICollectionView *collection = self.spaceCollections[key];
        BOOL visible = CGRectIntersectsRect(collection.frame, self.spacesPager.bounds);
        BOOL loaded = [self.loadedSpaces containsObject:key];
        if (visible == loaded) continue;
        BOOL wasLayingOut = self.layingOutSpaces;
        self.layingOutSpaces = YES;
        if (!visible) self.spaceOffsets[key] = @(MAX(0, collection.contentOffset.y));
        if (visible) [self.loadedSpaces addObject:key]; else [self.loadedSpaces removeObject:key];
        [collection reloadData];
        if (visible) {
            [collection layoutIfNeeded];
            CGFloat maximum = MAX(0, collection.contentSize.height-collection.bounds.size.height);
            collection.contentOffset = CGPointMake(0, MIN(maximum, [self.spaceOffsets[key] doubleValue]));
        }
        self.layingOutSpaces = wasLayingOut;
    }
}
- (void)reloadSpaceCells {
    for (UICollectionView *collection in self.spaceCollections.allValues) {
        collection.backgroundView.hidden = [self entriesForCollection:collection].count != 0;
        if ([self.loadedSpaces containsObject:collection.accessibilityIdentifier]) [collection reloadData];
    }
}
- (void)selectSpaceAtIndex:(NSUInteger)index animated:(BOOL)animated {
    if (index >= self.spaces.count || self.search.text.length) return;
    self.currentSpaceID = self.spaces[index][@"id"];
    LGSessionSpaceID = self.currentSpaceID;
    self.collection = self.spaceCollections[self.currentSpaceID];
    self.spaceControl.currentPage = index;
    CGPoint target = CGPointMake(index * self.spacesPager.bounds.size.width, 0);
    self.spaceTransitioning = animated && !CGPointEqualToPoint(target, self.spacesPager.contentOffset);
    self.spaceAnimationUntil = CACurrentMediaTime() + 1;
    [self.spacesPager setContentOffset:target animated:animated];
}
- (void)spaceControlChanged:(UIPageControl *)control {
    [self selectSpaceAtIndex:control.currentPage animated:YES];
}
- (void)moveDraggedAppToVisibleIndex:(NSUInteger)index {
    NSString *key = LGCustomizationKey(self.pressEntry);
    NSArray<LGEntry *> *items = [self entriesForCollection:self.collection];
    NSUInteger from = [items indexOfObject:self.pressEntry];
    if (from == NSNotFound || index == from || index >= items.count) return;
    NSArray *raw = self.spaces[LGSpaceIndex(self.spaces, self.currentSpaceID)][@"apps"];
    NSString *target = LGCustomizationKey(items[index]);
    NSMutableArray *without = [raw mutableCopy]; [without removeObject:key];
    NSUInteger destination = [without indexOfObject:target];
    if (destination == NSNotFound) return;
    if (index > from) destination++;
    NSMutableDictionary *oldFrames = [NSMutableDictionary new];
    for (NSIndexPath *path in self.collection.indexPathsForVisibleItems) {
        if (path.item < (NSInteger)items.count) oldFrames[LGCustomizationKey(items[path.item])] = [NSValue valueWithCGRect:[self.collection cellForItemAtIndexPath:path].frame];
    }
    self.spaces = LGMoveSpaceApp(self.spaces, key, self.currentSpaceID, destination);
    [self rebuildSpaces];
    if (!self.draggingCell) return;
    [self.collection layoutIfNeeded];
    NSArray *updated = [self entriesForCollection:self.collection];
    for (NSIndexPath *path in self.collection.indexPathsForVisibleItems) {
        if (path.item >= (NSInteger)updated.count) continue;
        LGCell *cell = (LGCell *)[self.collection cellForItemAtIndexPath:path];
        NSValue *old = oldFrames[LGCustomizationKey(updated[path.item])];
        if (!old) continue;
        CGRect previous = old.CGRectValue;
        cell.transform = CGAffineTransformMakeTranslation(previous.origin.x-cell.frame.origin.x, previous.origin.y-cell.frame.origin.y);
        [UIView animateWithDuration:0.16 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
            cell.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
}
- (void)crossSpaceEdge:(NSInteger)direction {
    NSString *key = LGCustomizationKey(self.pressEntry);
    NSArray *next = LGTransferSpaceApp(self.spaces, key, self.currentSpaceID, direction, NSUUID.UUID.UUIDString);
    if (next == self.spaces) return;
    self.spaces = next;
    NSUInteger destination = LGSpaceContainingApp(self.spaces, key);
    // Re-align the source after inserting on the left, then animate to the target.
    [self rebuildSpaces];
    if (!self.draggingCell) return;
    [self selectSpaceAtIndex:destination animated:YES];
}
- (NSUInteger)dragTargetIndexAtPoint:(CGPoint)point {
    NSArray *items = [self entriesForCollection:self.collection];
    if (!items.count) return NSNotFound;
    [self.collection layoutIfNeeded];
    CGRect last = [self.collection.collectionViewLayout layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:items.count-1 inSection:0]].frame;
    if (point.y > CGRectGetMaxY(last)) return items.count-1;
    CGFloat nearest = CGFLOAT_MAX;
    NSUInteger target = NSNotFound;
    for (UICollectionViewLayoutAttributes *attributes in [self.collection.collectionViewLayout layoutAttributesForElementsInRect:self.collection.bounds]) {
        if (attributes.representedElementCategory != UICollectionElementCategoryCell) continue;
        CGFloat distance = hypot(point.x-attributes.center.x, point.y-attributes.center.y);
        if (distance < nearest) { nearest = distance; target = attributes.indexPath.item; }
    }
    return target;
}
- (void)spaceDragTick {
    if (!self.draggingCell) return;
    if (!self.view.window || !self.onAppsTab || self.nativeMode || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self finishSpaceDragCancelled:YES]; return;
    }
    CGPoint finger = [self.longPress locationInView:self.panel];
    self.dragSnapshot.center = CGPointMake(finger.x-self.dragTouchOffset.x, finger.y-self.dragTouchOffset.y);
    CFTimeInterval now = CACurrentMediaTime();
    // Touch callbacks can arrive at 120Hz; scrolling/reordering remains bounded at
    // 20Hz, while the snapshot follows every touch. Animation completion gates flips.
    if (now-self.lastDragTick < 0.05) return;
    self.lastDragTick = now;
    if (self.spaceTransitioning) {
        if (now < self.spaceAnimationUntil) return;
        [self layoutSpacesAligned:YES]; // Recover if UIKit cancelled a scrolling completion.
    }
    CGRect viewport = self.spacesPager.frame;
    CGPoint local = CGPointMake(finger.x-viewport.origin.x, finger.y-viewport.origin.y);
    NSInteger edge = LGDragEdge(local.x, local.y, viewport.size.width, viewport.size.height);
    if (edge != self.dragEdge) { self.dragEdge = edge; self.dragEdgeSince = now; }
    if (edge) {
        if (now-self.dragEdgeSince >= 0.55) { self.dragEdgeSince = now; [self crossSpaceEdge:edge]; }
        return;
    }
    if (!CGRectContainsPoint(viewport, finger)) return;
    CGFloat offset = self.collection.contentOffset.y;
    CGFloat delta = local.y < 36 ? -12 : (local.y > viewport.size.height-36 ? 12 : 0);
    CGFloat maximum = MAX(0, self.collection.contentSize.height-self.collection.bounds.size.height);
    if (delta) self.collection.contentOffset = CGPointMake(0, MIN(maximum, MAX(0, offset+delta)));
    CGPoint point = [self.longPress locationInView:self.collection];
    [self moveDraggedAppToVisibleIndex:[self dragTargetIndexAtPoint:point]];
}
- (void)beginSpaceDrag {
    if (self.search.text.length) return;
    [self.view endEditing:YES];
    UICollectionViewCell *cell = [self.collection cellForItemAtIndexPath:self.pressIndexPath];
    UIView *snapshot = [cell snapshotViewAfterScreenUpdates:NO];
    if (!snapshot) { LGLog(@"Space drag skipped: no visible snapshot"); return; }
    self.dragOriginalSpaces = self.spaces;
    self.dragOriginalSpaceID = self.currentSpaceID;
    self.draggingCell = YES;
    self.dragEdge = 0;
    self.lastDragTick = 0;
    self.spaceAnimationUntil = 0;
    snapshot.frame = [self.collection convertRect:cell.frame toView:self.panel];
    CGPoint finger = [self.longPress locationInView:self.panel];
    self.dragTouchOffset = CGPointMake(finger.x-snapshot.center.x, finger.y-snapshot.center.y);
    snapshot.userInteractionEnabled = NO;
    snapshot.alpha = 0.94;
    snapshot.transform = CGAffineTransformMakeScale(1.06, 1.06);
    self.dragSnapshot = snapshot;
    [self.panel addSubview:snapshot];
    self.spacesPager.scrollEnabled = NO;
    self.spaceControl.enabled = NO;
    for (UICollectionView *collection in self.spaceCollections.allValues) collection.scrollEnabled = NO;
    cell.contentView.alpha = 0;
    __weak typeof(self) weakSelf = self;
    self.dragTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) { [weakSelf spaceDragTick]; }];
    [NSRunLoop.mainRunLoop addTimer:self.dragTimer forMode:NSRunLoopCommonModes];
    LGInteractionFeedback(self.view);
}
- (void)finishSpaceDragCancelled:(BOOL)cancelled {
    if (!self.draggingCell) { self.menuToken++; self.pressEntry = nil; return; }
    [self.dragTimer invalidate]; self.dragTimer = nil;
    self.draggingCell = NO;
    self.menuToken++;
    if (cancelled) { self.spaces = self.dragOriginalSpaces; self.currentSpaceID = self.dragOriginalSpaceID; }
    self.spaces = LGNormalizeSpaces(self.spaces, self.allEntriesByKey.allKeys);
    self.dragOriginalSpaces = nil;
    self.dragOriginalSpaceID = nil;
    self.spaceAnimationUntil = 0;
    [self rebuildSpaces];
    if (!cancelled) [self saveOrder];
    UIView *snapshot = self.dragSnapshot; self.dragSnapshot = nil;
    [UIView animateWithDuration:0.12 animations:^{ snapshot.alpha = 0; } completion:^(BOOL finished) { [snapshot removeFromSuperview]; }];
    self.pressEntry = nil;
}

#pragma mark - Long-press actions (hide / uninstall / reorder)

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    CGPoint point = [gesture locationInView:self.collection];
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            if (self.spacesPager.decelerating || self.spacesPager.dragging || self.spaceTransitioning || self.presentedViewController) return;
            NSIndexPath *indexPath = [self.collection indexPathForItemAtPoint:point];
            NSArray *items = [self entriesForCollection:self.collection];
            if (!indexPath || indexPath.item >= (NSInteger)items.count) return;
            self.pressIndexPath = indexPath;
            self.pressEntry = items[indexPath.item];
            self.pressStart = [gesture locationInView:self.panel];
            self.moved = NO;
            self.menuShown = NO;
            NSInteger token = ++self.menuToken;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!weakSelf || weakSelf.menuToken != token || weakSelf.moved || weakSelf.menuShown || !weakSelf.pressEntry) return;
                weakSelf.menuShown = YES;
                UICollectionViewCell *cell = [weakSelf.collection cellForItemAtIndexPath:weakSelf.pressIndexPath];
                [weakSelf showActionsForEntry:weakSelf.pressEntry cell:cell];
            });
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.pressEntry || self.menuShown) return;
            CGPoint finger = [gesture locationInView:self.panel];
            if (!self.moved && hypot(finger.x-self.pressStart.x, finger.y-self.pressStart.y) > 6) {
                self.moved = YES;
                self.menuToken++;
                [self beginSpaceDrag];
            }
            if (self.draggingCell) [self spaceDragTick];
            break;
        }
        case UIGestureRecognizerStateEnded: {
            self.menuToken++;
            if (self.draggingCell) {
                BOOL outside = !CGRectContainsPoint(self.spacesPager.frame, [gesture locationInView:self.panel]);
                if (!outside) {
                    // A quick release during a flip still lands in the destination,
                    // near the finger rather than off-screen at a long page's end.
                    [self layoutSpacesAligned:YES];
                    [self moveDraggedAppToVisibleIndex:[self dragTargetIndexAtPoint:[gesture locationInView:self.collection]]];
                }
                [self finishSpaceDragCancelled:outside];
            } else if (!self.moved && !self.menuShown && self.pressEntry) {
                [self showActionsForEntry:self.pressEntry cell:[self.collection cellForItemAtIndexPath:self.pressIndexPath]];
            }
            self.pressEntry = nil;
            break;
        }
        default:
            self.menuToken++;
            [self finishSpaceDragCancelled:YES];
            self.pressEntry = nil;
            break;
    }
}
- (void)showActionsForEntry:(LGEntry *)entry cell:(UICollectionViewCell *)cell {
    if (self.presentedViewController) return;
    LGInteractionFeedback(self.view);
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:entry.name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"修改名称" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf renameEntry:entry];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"更换图标" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf chooseImageForEntry:entry retries:3];
    }]];
    NSDictionary *custom = LGCustomization(entry);
    if (custom[@"name"]) [sheet addAction:[UIAlertAction actionWithTitle:@"恢复原名称" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf resetCustomization:@"name" forEntry:entry];
    }]];
    if (custom[@"icon"]) [sheet addAction:[UIAlertAction actionWithTitle:@"恢复原图标" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf resetCustomization:@"icon" forEntry:entry];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"隐藏" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf hideEntry:entry];
    }]];
    if (!entry.shared) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"卸载" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf confirmUninstallEntry:entry];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    // iPhone: leave the source unset so UIKit shows the standard bottom sheet.
    // Setting an anchor makes iOS 26 draw it as a bubble near the icon instead.
    if (sheet.popoverPresentationController && self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        sheet.popoverPresentationController.sourceView = cell ?: self.collection;
        sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.collection.bounds;
    }
    [self presentAlert:sheet retries:3];
}

- (void)presentAlert:(UIAlertController *)alert retries:(NSInteger)retries {
    alert.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    if (self.presentedViewController) {
        if (retries <= 0) { LGLog(@"Alert not shown: another controller is presented"); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentAlert:alert retries:retries - 1];
        });
        return;
    }
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}

- (void)hideEntry:(LGEntry *)entry {
    NSURL *metaURL = [entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"];
    NSMutableDictionary *meta = [[NSDictionary dictionaryWithContentsOfURL:metaURL] mutableCopy];
    if (!meta) meta = [NSMutableDictionary new];
    meta[@"isHidden"] = @YES;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:meta format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data || ![data writeToURL:metaURL atomically:YES]) {
        [self showAlertTitle:@"隐藏失败" message:@"无法写入应用元数据，请重试或改用原生列表。"];
        return;
    }
    [self refresh];
    LGLog(@"Hid an app via LCAppInfo.plist");
}

- (NSArray<NSString *> *)containerFoldersForEntry:(LGEntry *)entry {
    NSDictionary *meta = LGPlist([entry.url URLByAppendingPathComponent:@"LCAppInfo.plist"]);
    NSMutableArray<NSString *> *folders = [NSMutableArray new];
    for (NSDictionary *container in meta[@"LCContainers"]) {
        NSString *folder = [container isKindOfClass:NSDictionary.class] ? container[@"folderName"] : nil;
        if ([folder isKindOfClass:NSString.class] && folder.length) [folders addObject:folder];
    }
    return folders;
}

- (void)confirmUninstallEntry:(LGEntry *)entry {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"卸载「%@」？", entry.name]
                                                                   message:@"将删除应用包，此操作不可撤销。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"卸载" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self askDeleteDataForEntry:entry];
        });
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}

- (void)askDeleteDataForEntry:(LGEntry *)entry {
    NSArray<NSString *> *containers = [self containerFoldersForEntry:entry];
    if (containers.count == 0) {
        [self performUninstallEntry:entry deleteContainers:@[]];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"是否删除应用数据？"
                                                                   message:@"保留数据可以以后恢复；删除后不可找回。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"同时删除数据" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self performUninstallEntry:entry deleteContainers:containers];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保留数据" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self performUninstallEntry:entry deleteContainers:@[]];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentAlert:alert retries:3];
}

- (void)performUninstallEntry:(LGEntry *)entry deleteContainers:(NSArray<NSString *> *)containers {
    NSError *error = nil;
    if (![[NSFileManager defaultManager] removeItemAtURL:entry.url error:&error]) {
        [self showAlertTitle:@"卸载失败" message:[error localizedDescription] ?: @"无法删除应用包。"];
        return;
    }
    if (containers.count) {
        NSURL *dataRoot = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject URLByAppendingPathComponent:@"Data/Application"];
        for (NSString *folder in containers) {
            [[NSFileManager defaultManager] removeItemAtURL:[dataRoot URLByAppendingPathComponent:folder] error:nil];
        }
    }
    NSMutableArray<NSString *> *order = [[[NSUserDefaults standardUserDefaults] arrayForKey:LGOrder] mutableCopy];
    if (!order) order = [NSMutableArray new];
    [order removeObject:entry.folder];
    [[NSUserDefaults standardUserDefaults] setObject:order forKey:LGOrder];
    id customIcon = LGCustomization(entry)[@"icon"];
    LGSaveCustomization(entry, @{});
    LGRemoveCustomIcon(customIcon);
    [self refresh];
    [self showAlertTitle:@"已卸载" message:@"应用包已删除。建议完全退出并重新打开 LiveContainer，刷新原生列表。"];
}

#pragma mark - Reordering

- (void)saveOrder {
    [NSUserDefaults.standardUserDefaults setObject:self.spaces forKey:LGSpaces];
    NSMutableArray<NSString *> *folders = [NSMutableArray new], *nativeOrder = [NSMutableArray new];
    for (NSDictionary *space in self.spaces) {
        for (NSString *key in space[@"apps"]) {
            LGEntry *entry = self.allEntriesByKey[key];
            if (!entry) continue;
            [folders addObject:entry.folder];
            if (entry.bundleId.length) [nativeOrder addObject:[NSString stringWithFormat:@"%@:%@", entry.bundleId, entry.folder]];
        }
    }
    [NSUserDefaults.standardUserDefaults setObject:folders forKey:LGOrder];
    NSUserDefaults *group = LGAppGroupDefaults();
    if (group && [[group stringForKey:@"LCAppSortType"] isEqualToString:@"custom"]) [group setObject:nativeOrder forKey:@"LCCustomSortOrder"];
}

#pragma mark - Hidden apps unlock

- (void)footerTapped:(UIButton *)sender {
    if (self.hiddenUnlocked || self.unlockContext || !self.onAppsTab || self.nativeMode) return;
    CFTimeInterval now = CACurrentMediaTime();
    self.footerTapCount = LGNextTapCount(self.footerTapCount, self.lastFooterTap, now);
    self.lastFooterTap = now;
    if (self.footerTapCount < 3) return;
    self.footerTapCount = 0;
    [self requestHiddenUnlock];
}
- (BOOL)accessibilityUnlockHiddenApps:(UIAccessibilityCustomAction *)action {
    [self requestHiddenUnlock];
    return YES;
}
- (void)requestHiddenUnlock {
    if (self.hiddenUnlocked || self.unlockContext || self.presentedViewController || !self.onAppsTab || self.nativeMode) return;
    LGInteractionFeedback(self.view);
    LGLog(@"Hidden unlock requested");
    LAContext *context = [LAContext new];
    NSError *error = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
        if (error.code == LAErrorPasscodeNotSet) {
            [self setHiddenUnlocked:YES];
        } else {
            [self showAlertTitle:@"无法解锁隐藏应用" message:@"此设备没有可用的面容 ID 或密码。"];
        }
        return;
    }
    self.unlockContext = context;
    __weak typeof(self) weakSelf = self;
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"解锁隐藏应用" reply:^(BOOL success, NSError *authError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            LGGridController *grid = weakSelf;
            if (!grid || grid.unlockContext != context) return;
            grid.unlockContext = nil;
            if (success) {
                [grid setHiddenUnlocked:YES];
            } else if (authError.code != LAErrorUserCancel && authError.code != LAErrorSystemCancel) {
                [grid showAlertTitle:@"解锁失败" message:authError.localizedDescription ?: @"认证未通过。"];
            }
        });
    }];
}
- (void)dealloc {
    [self.unlockContext invalidate];
    [self.dragTimer invalidate];
    if (self.inactiveObserver) [NSNotificationCenter.defaultCenter removeObserver:self.inactiveObserver];
    if (self.nativeSearchObserver) [NSNotificationCenter.defaultCenter removeObserver:self.nativeSearchObserver];
    [self.navTapGuard.view removeGestureRecognizer:self.navTapGuard];
    // Never leave the host with a hidden search bar.
    [self lgSuppressNativeSearch:NO];
    [self lgFreezeHostContent:NO];
}
- (void)setHiddenUnlocked:(BOOL)unlocked {
    LGSessionHiddenUnlocked = unlocked;
    _hiddenUnlocked = unlocked;
    [self refresh];
    LGLog(@"Hidden apps unlocked for this session");
}

#pragma mark - Host search suppression / navigation guard

// LiveContainer's searchable sits in the navigation area. A double tap up there
// wakes it and its presentation covers our own search field, so the grid loses both
// its search bar and the space it occupied. Hiding the bar removes the entry point;
// the original state is restored in native mode.
- (void)lgSuppressNativeSearch:(BOOL)suppress {
    if (suppress) {
        UIWindow *window = self.view.window;
        if (!window) return;
        NSMutableArray<UIView *> *bars = [NSMutableArray array];
        LGCollectSearchBars(window.rootViewController.view, self.view, bars);
        BOOL changed = NO;
        for (UIView *bar in bars) {
            if (bar.hidden && !bar.userInteractionEnabled) continue;
            [self.suppressedSearchViews addObject:bar];
            bar.hidden = YES;
            bar.userInteractionEnabled = NO;
            changed = YES;
        }
        // The native field no longer reserves space at the top, so our own header has
        // to move up; without this the grid keeps the old offset for a frame.
        if (changed) [self.view setNeedsLayout];
    } else {
        for (UIView *bar in self.suppressedSearchViews.allObjects) {
            bar.hidden = NO;
            bar.userInteractionEnabled = YES;
        }
        if (self.suppressedSearchViews.count > 0) [self.view setNeedsLayout];
        [self.suppressedSearchViews removeAllObjects];
    }
}

// Swallow double taps in the host navigation area. Buttons are excluded so ➕ / ❓ /
// 🔗 / 排序 keep their single-tap behaviour; the guard only eats taps that land on
// blank navigation chrome.
- (void)lgEnsureNavGuard {
    if (self.nativeMode) return;
    UIView *navView = self.navigationController.view;
    if (!navView) return;
    if (self.navTapGuard.view == navView) return;
    [self.navTapGuard.view removeGestureRecognizer:self.navTapGuard];
    self.navTapGuard = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(lgNavTapGuardFired:)];
    self.navTapGuard.numberOfTapsRequired = 2;
    self.navTapGuard.cancelsTouchesInView = YES;
    self.navTapGuard.delegate = self;
    [navView addGestureRecognizer:self.navTapGuard];
    [self lgAdoptHostDoubleTaps:navView];
}

// cancelsTouchesInView only stops touch delivery, not another recognizer from
// recognising. Making the host's own double taps wait for ours is what actually
// keeps LiveContainer's searchable from firing.
- (void)lgAdoptHostDoubleTaps:(UIView *)root {
    if (!self.navTapGuard) return;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0, adopted = 0;
    while (stack.count > 0 && visited < 500) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        // Never make the grid's footer or its own controls wait for a host double tap.
        if (view == self.view) continue;
        visited++;
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if (gesture == self.navTapGuard) continue;
            if (![gesture isKindOfClass:UITapGestureRecognizer.class]) continue;
            if (((UITapGestureRecognizer *)gesture).numberOfTapsRequired != 2) continue;
            if ([self.adoptedGestures containsObject:gesture]) continue;
            @try { [gesture requireGestureRecognizerToFail:self.navTapGuard]; } @catch (__unused NSException *e) { continue; }
            [self.adoptedGestures addObject:gesture];
            adopted++;
        }
        [stack addObjectsFromArray:view.subviews];
    }
    // Only new adoptions are worth a line, and only once per session: the rescan runs
    // twice a second and used to print forever.
    if (adopted > 0 && !self.loggedNavAdoption) {
        self.loggedNavAdoption = YES;
        LGLog([NSString stringWithFormat:@"Nav guard adopted %lu host double tap(s)", (unsigned long)adopted]);
    }
}

// The expanded-search state is not a navigation-bar gesture: LiveContainer's own
// list reacts to a double tap / scroll-to-top and asks the search field to reveal,
// which grows the navigation bar and pushes everything down. Our overlay sits on
// top of that list, so the only reliable fix is to take the list's input away while
// the grid is showing. Everything recorded here is restored when the grid hides.
- (void)lgFreezeHostContent:(BOOL)freeze {
    UIView *host = self.view.superview;
    if (!host) return;
    if (freeze) {
        for (UIView *sub in host.subviews) {
            if (sub == self.view) continue;          // never touch our own overlay
            if (!sub.userInteractionEnabled) continue;
            [self.hostDisabledViews addObject:sub];
            sub.userInteractionEnabled = NO;
            [self lgFreezeScrollViewsIn:sub];
        }
        for (UIGestureRecognizer *gesture in host.gestureRecognizers) {
            if (!gesture.enabled) continue;
            [self.hostDisabledGestures addObject:gesture];
            gesture.enabled = NO;
        }
    } else {
        for (UIView *view in self.hostDisabledViews.allObjects) view.userInteractionEnabled = YES;
        for (UIGestureRecognizer *gesture in self.hostDisabledGestures.allObjects) gesture.enabled = YES;
        for (UIScrollView *scroll in self.hostFrozenScrollViews.allObjects) scroll.scrollsToTop = YES;
        [self.hostDisabledViews removeAllObjects];
        [self.hostDisabledGestures removeAllObjects];
        [self.hostFrozenScrollViews removeAllObjects];
    }
}

// `scrollsToTop` is a separate system path: it can scroll the list even when the
// view does not receive the touch itself, and scrolling to the top is exactly what
// reveals the native search field.
- (void)lgFreezeScrollViewsIn:(UIView *)root {
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (stack.count > 0 && visited < 400) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        visited++;
        if ([view isKindOfClass:UIScrollView.class] && ((UIScrollView *)view).scrollsToTop) {
            UIScrollView *scroll = (UIScrollView *)view;
            [self.hostFrozenScrollViews addObject:scroll];
            scroll.scrollsToTop = NO;
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

// Second layer: if the search UI still went active (SwiftUI can drive it without a
// recognizer we can see), collapse it right away instead of leaving a blank sheet
// covering the grid.
- (void)lgCollapseHostSearchIfNeeded {
    UINavigationController *nav = self.navigationController;
    if (!nav) return;
    UINavigationItem *item = nav.topViewController.navigationItem ?: self.parentViewController.navigationItem;
    if (@available(iOS 13.0, *)) {
        UISearchController *search = item.searchController;
        if (search && search.isActive) {
            search.active = NO;
            LGLog(@"Collapsed an activated host search");
        }
    }
}
- (void)lgNavTapGuardFired:(UITapGestureRecognizer *)gesture {
    LGLog(@"Swallowed a double tap in the host navigation area");
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer == self.longPress) {
        // The close badge is a button inside the cell; long pressing it must not start a
        // drag or open the cell menu.
        UIView *view = touch.view;
        if ([view isKindOfClass:UIButton.class] || [view.superview isKindOfClass:UIButton.class]) return NO;
        return YES;
    }
    if (gestureRecognizer != self.navTapGuard) return YES;
    if ([touch.view isDescendantOfView:self.view]) return NO;
    return !LGIsControlLike(touch.view);
}

- (void)mirrorNativeSearchText:(id)object {
    if (![object isKindOfClass:UITextField.class] || self.nativeMode) return;
    UITextField *field = (UITextField *)object;
    if ([field isDescendantOfView:self.view]) return;  // our own search bar
    if (![NSStringFromClass(field.class) containsString:@"Search"]) return;
    if (!self.search.hidden) return;                   // native field is not the visible one
    NSString *text = field.text ?: @"";
    if ([self.search.text isEqualToString:text]) return;
    self.search.text = text;
    [self filter];
}
- (void)showSettings {
    if (self.presentedViewController) return;
    LGSheetController *sheet = [LGSheetController new];
    sheet.nativeMode = self.nativeMode;
    sheet.summary = self.nativeMode
        ? @"原生列表模式下，网格设置暂不可用"
        : [NSString stringWithFormat:@"共 %lu 个应用 · 隐藏 %lu · 冲突 %lu · 异常 %lu",
           (unsigned long)self.entries.count,
           (unsigned long)LGCountHidden,
           (unsigned long)LGCountAmbiguous,
           (unsigned long)LGCountDamaged];
    sheet.columns = [NSUserDefaults.standardUserDefaults integerForKey:LGColumns];
    sheet.showNames = [NSUserDefaults.standardUserDefaults boolForKey:LGNames];
    sheet.compactTop = [NSUserDefaults.standardUserDefaults boolForKey:LGCompactTop];
    sheet.hasBackground = self.backgroundView.image != nil;
    sheet.iconScale = LGClampedIconScale([NSUserDefaults.standardUserDefaults doubleForKey:LGIconScale]);
    sheet.appearance = LGPreferredAppearance();
    sheet.overrideUserInterfaceStyle = self.overrideUserInterfaceStyle;
    __weak typeof(self) weakSelf = self;
    sheet.handler = ^(LGSheetAction action, CGFloat value) { [weakSelf handleSheetAction:action value:value]; };
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *presentation = sheet.sheetPresentationController;
        presentation.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                 UISheetPresentationControllerDetent.largeDetent];
        presentation.prefersGrabberVisible = YES;
        presentation.preferredCornerRadius = 24;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)handleSheetAction:(LGSheetAction)action value:(CGFloat)value {
    switch (action) {
        case LGSheetActionIconScale:
            [NSUserDefaults.standardUserDefaults setDouble:LGClampedIconScale(value) forKey:LGIconScale];
            [self updateIconLayout];
            break;
        case LGSheetActionAppearance:
            [NSUserDefaults.standardUserDefaults setInteger:(NSInteger)value forKey:LGAppearance];
            [self applyAppearance];
            break;
        case LGSheetActionColumns4:
        case LGSheetActionColumns5: {
            NSInteger columns = (action == LGSheetActionColumns4) ? 4 : 5;
            [NSUserDefaults.standardUserDefaults setInteger:columns forKey:LGColumns];
            [self updateIconLayout];
            [self reloadSpaceCells];
            break;
        }
        case LGSheetActionToggleNames: {
            BOOL names = [NSUserDefaults.standardUserDefaults boolForKey:LGNames];
            [NSUserDefaults.standardUserDefaults setBool:!names forKey:LGNames];
            [self updateIconLayout];
            [self reloadSpaceCells];
            break;
        }
        case LGSheetActionToggleCompact: {
            BOOL compact = [NSUserDefaults.standardUserDefaults boolForKey:LGCompactTop];
            [NSUserDefaults.standardUserDefaults setBool:!compact forKey:LGCompactTop];
            [self.view setNeedsLayout];
            break;
        }
        case LGSheetActionChooseBackground:
        case LGSheetActionRemoveBackground:
        case LGSheetActionExportLog: {
            // The sheet is dismissing; give UIKit a beat before presenting the
            // picker or the share sheet on top of it. The braces are required:
            // a block literal inside a case would otherwise be skipped by the
            // jumps to later case labels (error: cannot jump to this case label).
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (action == LGSheetActionChooseBackground) [self chooseBackground];
                else if (action == LGSheetActionRemoveBackground) [self removeBackground];
                else [self exportLog];
            });
            break;
        }
        case LGSheetActionSwitchMode:
            [self showNative];
            break;
        case LGSheetActionSwitchToGrid:
            [self showGrid];
            break;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self syncIconAppearance];
}
@end

static const void *LGOverlayKey = &LGOverlayKey;
// 挂载复查判定为"不是 App 列表页"（标题对不上）的页面打上此标记，
// 之后 LGIsAppListHost 一律拒绝，避免 detach → 重挂 → 再 detach 的死循环。
static const void *LGRejectedKey = &LGRejectedKey;
static NSHashTable<LGGridController *> *LGOverlays;

// Only the tab bar controller knows a tab change is happening. Polling it means the
// grid comes back up to one tick late, which reads as a flash of the native list;
// hooking the setter puts the panel back in the same runloop turn, before the frame
// is composited. Lives on the concrete SwiftUI subclass when it exists, because that
// subclass overrides the setters and would never reach a hook on the base class.
static void LGRefreshAllTabVisibility(void) {
    for (LGGridController *grid in LGOverlays) [grid lgUpdateTabVisibilityForce:YES];
}

static BOOL LGTabHookInstalled = NO;
static NSInteger LGTabHookAttempts = 0;
static IMP LGOriginalSelectIndex;
static IMP LGOriginalSelectController;

static void LGInstallTabSwitchHook(void) {
    // Bounded retries: the class does not exist during the dyld constructor, and
    // hooking the base class is pointless when the subclass overrides the setters.
    if (LGTabHookInstalled || LGTabHookAttempts > 30) return;
    LGTabHookAttempts++;
    Class cls = NSClassFromString(@"SwiftUI.UIKitTabBarController");
    if (!cls) return;
    BOOL hooked = NO;
    SEL indexSel = @selector(setSelectedIndex:);
    Method indexMethod = class_getInstanceMethod(cls, indexSel);
    if (indexMethod) {
        IMP replacement = imp_implementationWithBlock(^(UITabBarController *tab, NSUInteger index) {
            if (LGOriginalSelectIndex) ((void (*)(id, SEL, NSUInteger))LGOriginalSelectIndex)(tab, indexSel, index);
            LGRefreshAllTabVisibility();
        });
        IMP previous = method_setImplementation(indexMethod, replacement);
        if (previous) { LGOriginalSelectIndex = previous; hooked = YES; }
    }
    SEL controllerSel = @selector(setSelectedViewController:);
    Method controllerMethod = class_getInstanceMethod(cls, controllerSel);
    if (controllerMethod) {
        IMP replacement = imp_implementationWithBlock(^(UITabBarController *tab, UIViewController *controller) {
            if (LGOriginalSelectController) ((void (*)(id, SEL, id))LGOriginalSelectController)(tab, controllerSel, controller);
            LGRefreshAllTabVisibility();
        });
        IMP previous = method_setImplementation(controllerMethod, replacement);
        if (previous) { LGOriginalSelectController = previous; hooked = YES; }
    }
    LGTabHookInstalled = hooked;
}

static NSString *LGTitle(void) {
    // Called on every layout pass by the appearance hook, so resolve it once.
    static NSString *cached;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *bundle = LGGet(NSUserDefaults.class, @"lcMainBundle");
        cached = [bundle localizedStringForKey:@"lc.appList.myApps" value:@"My Apps" table:nil];
    });
    return cached;
}
static UIViewController *LGFindList(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded || !vc.view.window || vc.view.hidden) return nil;
    if ([vc isKindOfClass:LGGridController.class]) return nil;
    if ([vc isKindOfClass:UITabBarController.class]) return LGFindList(((UITabBarController *)vc).selectedViewController);
    if ([vc isKindOfClass:UINavigationController.class]) {
        UINavigationController *nav = (id)vc;
        UIViewController *top = nav.topViewController;
        // Do not cover pushed management screens or unknown SwiftUI hierarchies.
        NSString *title = top.navigationItem.title ?: nav.navigationBar.topItem.title;
        NSString *hostingClass = NSStringFromClass(top.class);
        BOOL isHosting = [hostingClass containsString:@"HostingController"];
        BOOL titleMatches = [title isEqualToString:LGTitle()] || title.length == 0;
        if (nav.viewControllers.count == 1 && isHosting && titleMatches) return top;
        return nil;
    }
    for (UIViewController *child in vc.childViewControllers) {
        UIViewController *found = LGFindList(child);
        if (found) return found;
    }
    return nil;
}

// Re-entrancy guard for the synchronous layout below: forcing layout inside a
// layout callback would recurse.
static BOOL LGForcingLayout = NO;

// A replaced overlay used to be dropped by clearing the association only. The host
// still retained it as a child view controller, so every SwiftUI rebuild left another
// live grid laying itself out (and logging) behind the current one. Detach it fully.
static void LGDetachOverlay(LGGridController *grid) {
    if (!grid) return;
    [grid willMoveToParentViewController:nil];
    [grid.view removeFromSuperview];
    [grid removeFromParentViewController];
    [LGOverlays removeObject:grid];
}

// Mounting is shared by the polling tick and by the UIKit appearance hooks. The
// hooks are the ones that matter on cold start: they run before the host page is
// composited, so the grid is already in place for the very first frame.
static LGGridController *LGMountOverlay(UIViewController *host) {
    if (!host || !host.view) return nil;
    LGGridController *grid = objc_getAssociatedObject(host, LGOverlayKey);
    if (grid && grid.view.superview == host.view) return grid;
    if (grid) {
        LGDetachOverlay(grid);
        objc_setAssociatedObject(host, LGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    grid = [LGGridController new];
    [host addChildViewController:grid];
    grid.view.translatesAutoresizingMaskIntoConstraints = NO;
    [host.view addSubview:grid.view];
    // Cover the host view edge to edge: the native list may extend under the
    // translucent tab bar, and leaving that strip uncovered leaks the unmodified
    // rows through the glass. Content is inset by safeAreaInsets inside
    // LGGridController instead.
    [NSLayoutConstraint activateConstraints:@[
        [grid.view.leadingAnchor constraintEqualToAnchor:host.view.leadingAnchor],
        [grid.view.trailingAnchor constraintEqualToAnchor:host.view.trailingAnchor],
        [grid.view.topAnchor constraintEqualToAnchor:host.view.topAnchor],
        [grid.view.bottomAnchor constraintEqualToAnchor:host.view.bottomAnchor]
    ]];
    [grid didMoveToParentViewController:host];
    objc_setAssociatedObject(host, LGOverlayKey, grid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!LGOverlays) LGOverlays = [NSHashTable weakObjectsHashTable];
    [LGOverlays addObject:grid];
    // The overlay's own frames are only computed in viewDidLayoutSubviews. Mounting
    // from a timer callback does not schedule one before the frame is composited,
    // which left the first frame as an empty transparent overlay — the native list
    // showing straight through. Lay out synchronously while the host still has a
    // size; skip it during a layout callback, where it would recurse.
    if (!LGForcingLayout && !CGSizeEqualToSize(host.view.bounds.size, CGSizeZero)) {
        LGForcingLayout = YES;
        [host.view layoutIfNeeded];
        LGForcingLayout = NO;
    }
    // LC may still be loading its own list when the page first appears — the hook
    // fires earlier than the old timer did. Only a scan that came back empty is
    // worth repeating; reloading on every mount would make the icons blink.
    if (grid.entries.count == 0) {
        __weak LGGridController *weakGrid = grid;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakGrid refresh];
        });
    }
    LGLog([NSString stringWithFormat:@"Mounted on native app-list hosting controller after %.0f ms (safe.top=%.1f navBottom=%.1f)",
           (CFAbsoluteTimeGetCurrent() - LGStartTime) * 1000.0,
           host.view.safeAreaInsets.top, [grid lgTopInset]]);
    // Mount recheck: a popup's SwiftUI hosting (crash-log sheet, error alert) has an
    // empty navigation title at first layout, so it passes every check above and a
    // grid would get mounted INSIDE the popup (dragging the sheet dragged the icons).
    // Once its navigationTitle lands ("错误" etc.) the title no longer matches the
    // Apps title: detach and mark the page as rejected so the tick cannot remount it.
    // A real Apps page only ever has an empty title or the localized Apps title.
    __weak UIViewController *weakHost = host;
    __weak LGGridController *checkGrid = grid;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *h = weakHost;
        LGGridController *g = checkGrid;
        if (!h || !g || !h.isViewLoaded) return;
        if (objc_getAssociatedObject(h, LGOverlayKey) != g) return;   // replaced meanwhile
        UINavigationController *nav = h.navigationController;
        NSString *title = h.navigationItem.title ?: nav.navigationBar.topItem.title;
        if (title.length == 0 || [title isEqualToString:LGTitle()]) return;
        LGLog([NSString stringWithFormat:@"Grid mount recheck failed (title=%@); detaching", title]);
        objc_setAssociatedObject(h, LGRejectedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(h, LGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LGDetachOverlay(g);
    });
    return grid;
}

// Same shape test as LGFindList, minus the on-screen requirement: the appearance
// hooks fire before the page has a window, which is exactly the point.
static BOOL LGIsAppListHost(UIViewController *vc) {
    if (!vc || [vc isKindOfClass:LGGridController.class]) return NO;
    // Pages rejected after a mount recheck (their navigation title turned out to be
    // something other than the Apps title, i.e. a popup hosting) never get another grid.
    if (objc_getAssociatedObject(vc, LGRejectedKey)) return NO;
    if (!strstr(class_getName(vc.class), "HostingController")) return NO;
    UINavigationController *nav = vc.navigationController;
    if (!nav || nav.viewControllers.count != 1 || nav.topViewController != vc) return NO;
    // Never claim a background tab: its page is built ahead of time and would get
    // a grid that belongs to another screen.
    UIViewController *child = vc;
    UIViewController *parent = vc.parentViewController;
    while (parent) {
        if ([parent isKindOfClass:UITabBarController.class]) {
            if (((UITabBarController *)parent).selectedViewController != child) return NO;
            break;
        }
        child = parent;
        parent = parent.parentViewController;
    }
    NSString *title = vc.navigationItem.title ?: nav.navigationBar.topItem.title;
    return title.length == 0 || [title isEqualToString:LGTitle()];
}

static void LGDumpController(UIViewController *vc, NSUInteger depth, NSMutableString *out) {
    if (!vc || depth > 6 || out.length > 1600) return;
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    NSString *title = vc.navigationItem.title ?: vc.title;
    [out appendFormat:@"%@%@%@%@\n", indent, NSStringFromClass(vc.class),
        vc.isViewLoaded ? (vc.view.window ? @" [on-screen]" : @" [loaded]") : @" [no-view]",
        title.length ? [NSString stringWithFormat:@" \"%@\"", title] : @""];
    for (UIViewController *child in vc.childViewControllers) LGDumpController(child, depth + 1, out);
}
static void LGDumpWindows(void) {
    NSMutableString *out = [NSMutableString string];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha == 0) continue;
            [out appendFormat:@"window level=%.1f root=%@\n", window.windowLevel, NSStringFromClass(window.rootViewController.class)];
            LGDumpController(window.rootViewController, 1, out);
        }
    }
    // Classes/titles only: no app names, bundle ids or container paths.
    LGLog([NSString stringWithFormat:@"No host matched after 6s; view hierarchy:\n%@", out]);
}

static void LGTick(void) {
    // The tab bar controller class may not exist yet during the dyld constructor.
    if (!LGTabHookInstalled) LGInstallTabSwitchHook();
    static BOOL loggedTabHook = NO;
    if (LGTabHookInstalled && !loggedTabHook) {
        loggedTabHook = YES;
        LGLog(@"Tab switch hook active (setSelectedIndex / setSelectedViewController)");
    }
    // Inactive is normal during the launch animation; only skip when backgrounded.
    if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
    static BOOL loggedFirstTick = NO;
    if (!loggedFirstTick) {
        loggedFirstTick = YES;
        LGLog([NSString stringWithFormat:@"First tick after %.0f ms (appState=%ld)",
               (CFAbsoluteTimeGetCurrent() - LGStartTime) * 1000.0,
               (long)UIApplication.sharedApplication.applicationState]);
    }
    NSHashTable *active = [NSHashTable weakObjectsHashTable];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState == UISceneActivationStateUnattached || scene.activationState == UISceneActivationStateBackground) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden || window.alpha == 0 || window.windowLevel != UIWindowLevelNormal) continue;
            UIViewController *host = LGFindList(window.rootViewController);
            if (!host) continue;
            LGGridController *grid = objc_getAssociatedObject(host, LGOverlayKey);
            if (grid && grid.view.superview != host.view) {
                // SwiftUI rebuilt the page view under us; drop the stale overlay so
                // it is mounted fresh below instead of silently doing nothing.
                LGDetachOverlay(grid);
                objc_setAssociatedObject(host, LGOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                grid = nil;
            }
            if (grid) {
                // SwiftUI re-inserts its own content when a tab comes back; without
                // this the native list paints above our overlay until the next tick.
                if (host.view.subviews.lastObject != grid.view) [host.view bringSubviewToFront:grid.view];
                [active addObject:grid];
                continue;
            }
            grid = LGMountOverlay(host);
            if (grid) [active addObject:grid];
        }
    }
    // Snapshot enumeration: grid state changes during the loop (tab visibility,
    // layout) must not mutate the hash table mid-enumeration.
    for (LGGridController *grid in LGOverlays.allObjects) {
        // Independent of `active`: when SwiftUI swaps tab containers the host page can
        // drop out of the window entirely, and this is the only thing that brings the
        // overlay back when the Apps tab returns.
        [grid lgUpdateTabVisibility];
        // Never hide the overlay while the host page is off-screen (tab switch,
        // pushed sheet): the view is simply not visible then, and hiding it makes
        // the native list flash for up to one tick when the user comes back.
        if ([active containsObject:grid]) {
            if (grid.wasAway) {
                grid.wasAway = NO;
                // One missed tick is normal while SwiftUI swaps its hierarchy; only a
                // real absence is worth a rescan. Without this guard the list reloaded
                // and logged "Loaded N app(s)" several times a second.
                if (grid.awaySince > 0 && CFAbsoluteTimeGetCurrent() - grid.awaySince > 0.4) [grid refresh];
                grid.awaySince = 0;
            }
            [grid lgSyncLayout];
        } else if (!grid.wasAway) {
            grid.wasAway = YES;
            grid.awaySince = CFAbsoluteTimeGetCurrent();
        }
    }
    static CFTimeInterval idleSince = 0;
    static BOOL dumpedHierarchy = NO;
    if (LGOverlays.count == 0) {
        if (idleSince == 0) idleSince = CFAbsoluteTimeGetCurrent();
        if (!dumpedHierarchy && CFAbsoluteTimeGetCurrent() - idleSince > 6) {
            dumpedHierarchy = YES;
            LGDumpWindows();
        }
    } else {
        idleSince = 0;
    }
}

#pragma mark - Appearance hooks (system level)

// Cold start used to depend on the 16ms timer, so the host page could be
// composited once with the native list before the overlay landed. These two UIKit
// callbacks both run inside the pass that produces that frame: viewWillAppear:
// precedes the first layout, and viewDidLayoutSubviews: happens while the frame is
// being laid out. Mounting there makes the overlay part of the frame that gets
// drawn instead of the frame after it.
@interface UIViewController (LCGridEarlyMount)
- (void)lg_earlyViewWillAppear:(BOOL)animated;
- (void)lg_earlyViewDidLayoutSubviews;
@end

@implementation UIViewController (LCGridEarlyMount)
- (void)lg_earlyViewWillAppear:(BOOL)animated {
    [self lg_earlyViewWillAppear:animated];   // original IMP after the exchange
    if (LGIsAppListHost(self)) LGMountOverlay(self);
}
- (void)lg_earlyViewDidLayoutSubviews {
    [self lg_earlyViewDidLayoutSubviews];
    if (!LGForcingLayout && LGIsAppListHost(self)) LGMountOverlay(self);
}
@end

static BOOL LGWillAppearHooked = NO;
static BOOL LGDidLayoutHooked = NO;

static void LGInstallAppearanceHooks(void) {
    static BOOL installed = NO;
    if (installed) return;
    installed = YES;
    Class cls = UIViewController.class;
    Method will = class_getInstanceMethod(cls, @selector(viewWillAppear:));
    Method mineWill = class_getInstanceMethod(cls, @selector(lg_earlyViewWillAppear:));
    Method layout = class_getInstanceMethod(cls, @selector(viewDidLayoutSubviews));
    Method mineLayout = class_getInstanceMethod(cls, @selector(lg_earlyViewDidLayoutSubviews));
    if (will && mineWill) {
        method_exchangeImplementations(will, mineWill);
        LGWillAppearHooked = YES;
    }
    // Never invent the method when the original is missing: the replacement calls
    // itself through that selector, so it would recurse forever.
    if (layout && mineLayout) {
        method_exchangeImplementations(layout, mineLayout);
        LGDidLayoutHooked = YES;
    }
    // Logging is deferred to the first main-queue turn: this runs inside a dyld
    // constructor, where file IO through NSFileManager is best left alone.
}

__attribute__((constructor)) static void LGInitialize(void) {
    @autoreleasepool {
        if (!LGHost()) return;
        // Everything the hooks touch must exist before the first UI callback, so it
        // is set up synchronously here rather than on the next main-queue turn.
        LGOverlays = [NSHashTable weakObjectsHashTable];
        LGStartTime = CFAbsoluteTimeGetCurrent();
        [NSUserDefaults.standardUserDefaults registerDefaults:@{LGColumns:@4, LGNames:@YES, LGCompactTop:@YES, LGIconScale:@1.0, LGAppearance:@0}];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:LGNative];
        LGInstallAppearanceHooks();
        LGInstallTabSwitchHook();
        LGInstallNativeCustomizationHooks();
        dispatch_async(dispatch_get_main_queue(), ^{
            // Start every launch with a clean log. LGLog appends and only rewrites past
            // 128 KB, so old processes' lines used to pile up and the exported file was
            // mostly history. One session per file is what the export button implies.
            [NSFileManager.defaultManager removeItemAtPath:LGLogPath() error:nil];
            LGLog([NSString stringWithFormat:@"Host gate passed: LiveContainer %@ (>= 3.8.0); %@ loaded; hooks viewWillAppear=%d viewDidLayoutSubviews=%d",
                   LGDetectedVersion ?: @"?", LGLoadedName(), LGWillAppearHooked, LGDidLayoutHooked]);
            LGLog(LGNativeHooksInstalled ? @"Native customization hooks installed" : @"Native customization unavailable: LCAppInfo interface mismatch; grid only");
            // Polling is now only a safety net: the appearance hooks do the real
            // mount before the first frame. The tick still matters for pages that
            // never go through viewWillAppear (SwiftUI rebuilding the page under a
            // live overlay) and for keeping the badge state fresh.
            // 0.1s discovery: a 1s poll is what made returning to the App tab show
            // the native list for about a second before the grid reappeared.
            NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) { LGTick(); }];
            timer.tolerance = 0.03;
            // Startup burst: poll at 30ms for the first 1.2s so the overlay lands on
            // the host page within one frame instead of one 100ms tick. It stops as
            // soon as the burst window ends; the steady 0.1s timer takes over.
            LGTick();
            // 16ms = one frame. The native list paints once before the overlay
            // mounts, and this burst is what shortens that flash; going lower only
            // burns CPU, since the host view does not exist until SwiftUI builds it.
            [NSTimer scheduledTimerWithTimeInterval:0.016 repeats:YES block:^(NSTimer *burstTimer) {
                LGTick();
                if (CFAbsoluteTimeGetCurrent() - LGStartTime > 1.6) [burstTimer invalidate];
            }];
            [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                LGTick();
                // Pick up apps installed/removed while the host was in background.
                for (LGGridController *grid in LGOverlays) {
                    grid.footerTapCount = 0;
                    [grid refresh];
                }
            }];
        });
    }
}

#pragma mark - Settings sheet implementation

@implementation LGSheetController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    UIScrollView *scroll = [UIScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];

    UIStackView *root = [UIStackView new];
    root.axis = UILayoutConstraintAxisVertical;
    root.spacing = 16;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:root];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [root.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:10],
        [root.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:20],
        [root.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-20],
        [root.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [root.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-40],
    ]];

    [root addArrangedSubview:[self headerView]];

    UILabel *summary = [UILabel new];
    summary.text = self.summary;
    summary.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    summary.textColor = UIColor.secondaryLabelColor;
    summary.numberOfLines = 0;
    summary.adjustsFontForContentSizeCategory = YES;
    [root addArrangedSubview:summary];
    [root setCustomSpacing:6 afterView:summary];

    if (self.nativeMode) {
        [self buildNativeBranchInRoot:root];
        return;
    }

    UISegmentedControl *columns = [[UISegmentedControl alloc] initWithItems:@[@"4 列", @"5 列"]];
    columns.selectedSegmentIndex = self.columns == 5 ? 1 : 0;
    [columns addTarget:self action:@selector(columnsChanged:) forControlEvents:UIControlEventValueChanged];
    [columns.widthAnchor constraintEqualToConstant:150].active = YES;
    [root addArrangedSubview:[self cardWithRows:@[[self rowWithTitle:@"列数" control:columns]]]];
    [root setCustomSpacing:6 afterView:root.arrangedSubviews.lastObject];

    self.iconScaleLabel = [UILabel new];
    self.iconScaleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UISlider *size = [UISlider new];
    size.minimumValue = 0.75;
    size.maximumValue = 1.25;
    size.value = self.iconScale;
    size.accessibilityLabel = @"图标大小，中央为默认";
    [size addTarget:self action:@selector(iconScaleChanged:) forControlEvents:UIControlEventValueChanged];
    [self updateIconScaleLabel:size];
    [root addArrangedSubview:[self settingCardWithTitle:self.iconScaleLabel control:size]];

    UILabel *appearanceTitle = [UILabel new];
    appearanceTitle.text = @"外观";
    appearanceTitle.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UISegmentedControl *appearance = [[UISegmentedControl alloc] initWithItems:@[@"跟随系统", @"保留白天", @"保留夜间"]];
    appearance.selectedSegmentIndex = self.appearance;
    appearance.accessibilityLabel = @"外观";
    [appearance addTarget:self action:@selector(appearanceChanged:) forControlEvents:UIControlEventValueChanged];
    [root addArrangedSubview:[self settingCardWithTitle:appearanceTitle control:appearance]];

    UISwitch *names = [UISwitch new];
    names.on = self.showNames;
    [names addTarget:self action:@selector(namesChanged:) forControlEvents:UIControlEventValueChanged];
    UISegmentedControl *spacing = [[UISegmentedControl alloc] initWithItems:@[@"紧凑", @"宽松"]];
    spacing.selectedSegmentIndex = self.compactTop ? 0 : 1;
    [spacing addTarget:self action:@selector(spacingChanged:) forControlEvents:UIControlEventValueChanged];
    [spacing.widthAnchor constraintEqualToConstant:150].active = YES;
    [root addArrangedSubview:[self cardWithRows:@[
        [self rowWithTitle:@"应用名称" control:names],
        [self separator],
        [self rowWithTitle:@"顶部间距" control:spacing],
    ]]];
    [root setCustomSpacing:6 afterView:root.arrangedSubviews.lastObject];

    NSMutableArray<UIView *> *backgroundRows = [NSMutableArray array];
    [backgroundRows addObject:[self rowWithTitle:@"背景图片" control:[self pillButton:(self.hasBackground ? @"更换" : @"选择") action:@selector(chooseTapped)]]];
    if (self.hasBackground) {
        [backgroundRows addObject:[self separator]];
        UIButton *remove = [self pillButton:@"移除" action:@selector(removeTapped)];
        remove.tintColor = UIColor.systemRedColor;
        [backgroundRows addObject:[self rowWithTitle:@"恢复默认底色" control:remove]];
    }
    [root addArrangedSubview:[self cardWithRows:backgroundRows]];
    [root setCustomSpacing:6 afterView:root.arrangedSubviews.lastObject];

    UIButton *shortPulse = [self pillButton:@"测试短震" action:@selector(testHaptic:)];
    UIButton *systemPulse = [self pillButton:@"系统触感" action:@selector(testHaptic:)];
    systemPulse.tag = 1;
    self.hapticStatus = [UILabel new];
    self.hapticStatus.text = @"测试后若仍没有触感，请导出调试日志。";
    self.hapticStatus.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.hapticStatus.textColor = UIColor.secondaryLabelColor;
    self.hapticStatus.numberOfLines = 0;
    [root addArrangedSubview:[self cardWithRows:@[
        [self rowWithTitle:@"触觉反馈" control:shortPulse], [self separator],
        [self rowWithTitle:@"对比测试" control:systemPulse]
    ]]];
    [root addArrangedSubview:self.hapticStatus];

    // Plain row on the sheet background: no card, no separator, no shadow. It reads as
    // a secondary action, which is what it is.
    UIButton *log = [UIButton buttonWithType:UIButtonTypeSystem];
    [log setTitle:@"导出调试日志" forState:UIControlStateNormal];
    log.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    log.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    [log addTarget:self action:@selector(exportTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *logRow = [UIView new];
    log.translatesAutoresizingMaskIntoConstraints = NO;
    [logRow addSubview:log];
    [NSLayoutConstraint activateConstraints:@[
        [logRow.heightAnchor constraintEqualToConstant:52],
        [log.leadingAnchor constraintEqualToAnchor:logRow.leadingAnchor constant:16],
        [log.trailingAnchor constraintEqualToAnchor:logRow.trailingAnchor],
        [log.centerYAnchor constraintEqualToAnchor:logRow.centerYAnchor],
    ]];
    [root addArrangedSubview:logRow];
    [root setCustomSpacing:20 afterView:logRow];

    UIButton *switchMode = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"切换到原生列表";
    config.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    switchMode.configuration = config;
    [switchMode.heightAnchor constraintEqualToConstant:50].active = YES;
    [switchMode addTarget:self action:@selector(switchTapped) forControlEvents:UIControlEventTouchUpInside];
    [root addArrangedSubview:switchMode];
}

// Native mode: one action, no grid options.
- (void)buildNativeBranchInRoot:(UIStackView *)root {
    UILabel *hint = [UILabel new];
    hint.text = @"当前显示的是原生列表。宫格布局的设置项等切回宫格后再调整。";
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    hint.adjustsFontForContentSizeCategory = YES;
    [root addArrangedSubview:hint];
    [root setCustomSpacing:20 afterView:hint];

    UIButton *switchMode = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"切换到宫格布局";
    config.image = [UIImage systemImageNamed:@"square.grid.3x3.fill"];
    config.imagePadding = 8;
    config.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    switchMode.configuration = config;
    [switchMode.heightAnchor constraintEqualToConstant:52].active = YES;
    [switchMode addTarget:self action:@selector(switchTapped) forControlEvents:UIControlEventTouchUpInside];
    [root addArrangedSubview:switchMode];

    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem];
    [cancel setTitle:@"取消" forState:UIControlStateNormal];
    [cancel addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [root addArrangedSubview:cancel];
}

- (UIView *)headerView {
    UILabel *title = [UILabel new];
    title.text = self.nativeMode ? @"布局" : @"网格设置";
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    title.adjustsFontForContentSizeCategory = YES;
    [title setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    close.tintColor = UIColor.tertiaryLabelColor;
    [close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [close.widthAnchor constraintEqualToConstant:30].active = YES;
    [close.heightAnchor constraintEqualToConstant:30].active = YES;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[title, [UIView new], close]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

- (UIView *)rowWithTitle:(NSString *)title control:(UIView *)control {
    UIView *row = [UIView new];
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    label.adjustsFontForContentSizeCategory = YES;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:label];
    [row addSubview:control];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:52],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:16],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:control.leadingAnchor constant:-12],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-16],
        [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [control.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:8],
        [control.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor constant:-8],
    ]];
    return row;
}

- (UIView *)cardWithRows:(NSArray<UIView *> *)rows {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *card = [UIView new];
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 14;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
    ]];
    return card;
}

- (UIView *)settingCardWithTitle:(UIView *)title control:(UIControl *)control {
    // Stack vertically so the three appearance choices also fit a 320pt-wide phone.
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[title, control]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.layoutMarginsRelativeArrangement = YES;
    stack.layoutMargins = UIEdgeInsetsMake(12, 16, 12, 16);
    [control.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return [self cardWithRows:@[stack]];
}
- (void)updateIconScaleLabel:(UISlider *)slider {
    NSInteger percent = lround(slider.value * 100);
    self.iconScaleLabel.text = [NSString stringWithFormat:@"图标大小 · %ld%%%@", (long)percent, percent == 100 ? @"（默认）" : @""];
    slider.accessibilityValue = [NSString stringWithFormat:@"%ld%%", (long)percent];
}
- (void)testHaptic:(UIButton *)button {
    self.hapticStatus.text = @"正在请求触觉反馈…";
    __weak typeof(self) weakSelf = self;
    [LGHaptics.shared playInView:self.view systemOnly:button.tag == 1 completion:^(NSString *status) {
        weakSelf.hapticStatus.text = status;
    }];
}
- (void)iconScaleChanged:(UISlider *)slider {
    CGFloat value = round(slider.value * 100) / 100;
    if (fabs(value - 1.0) <= 0.025) value = 1.0;  // easy to return to the center default
    slider.value = value;
    [self updateIconScaleLabel:slider];
    if (self.handler) self.handler(LGSheetActionIconScale, value);
}
- (void)appearanceChanged:(UISegmentedControl *)control {
    self.appearance = control.selectedSegmentIndex;
    self.overrideUserInterfaceStyle = self.appearance;
    if (self.handler) self.handler(LGSheetActionAppearance, self.appearance);
}

- (UIView *)separator {
    UIView *line = [UIView new];
    line.backgroundColor = UIColor.separatorColor;
    [line.heightAnchor constraintEqualToConstant:0.5].active = YES;
    return line;
}

- (UIButton *)pillButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *config = [UIButtonConfiguration grayButtonConfiguration];
    config.title = title;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 14, 6, 14);
    button.configuration = config;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// Live settings (columns/names/spacing) apply behind the sheet without closing
// it; anything that presents another controller runs after dismissal.
- (void)fire:(LGSheetAction)action dismiss:(BOOL)dismiss {
    void (^handler)(LGSheetAction, CGFloat) = self.handler;
    if (!dismiss) {
        if (handler) handler(action, 0);
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) handler(action, 0);
    }];
}

- (void)closeTapped { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)columnsChanged:(UISegmentedControl *)control { [self fire:(control.selectedSegmentIndex == 0 ? LGSheetActionColumns4 : LGSheetActionColumns5) dismiss:NO]; }
- (void)namesChanged:(UISwitch *)control { [self fire:LGSheetActionToggleNames dismiss:NO]; }
- (void)spacingChanged:(UISegmentedControl *)control { [self fire:LGSheetActionToggleCompact dismiss:NO]; }
- (void)chooseTapped { [self fire:LGSheetActionChooseBackground dismiss:YES]; }
- (void)removeTapped { [self fire:LGSheetActionRemoveBackground dismiss:YES]; }
- (void)exportTapped { [self fire:LGSheetActionExportLog dismiss:YES]; }
- (void)switchTapped {
    [self fire:(self.nativeMode ? LGSheetActionSwitchToGrid : LGSheetActionSwitchMode) dismiss:YES];
}

@end

