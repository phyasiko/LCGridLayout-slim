#!/usr/bin/env python3
"""Run the source's layout/tap/customization helpers on macOS, without UIKit or device claims.

The Objective-C functions are extracted unchanged from LCGridLayout.m. The in-memory
defaults fixture prevents the tests from touching the user's preferences or app data.
"""
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
source = (ROOT / "Sources/LCGridLayout.m").read_text()


def function(name):
    match = re.search(r"^static [^\n]+\b" + name + r"\([^\n]*\)\s*\{", source, re.M)
    assert match, name
    start = match.start()
    pos = source.index("{", start)
    depth = 1
    end = pos + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


entry = source[source.index("@interface LGEntry"):source.index("static NSString *LGCustomizationKey")]
helpers = "\n".join(function(name) for name in (
    "LGClampedIconScale", "LGIconSide", "LGFooterHeight", "LGNextTapCount",
    "LGPreferredAppearance", "LGCustomizationKey", "LGCustomization", "LGSaveCustomization", "LGCustomIconURL",
    "LGGet", "LGValidCustomName", "LGNativeCustomizationKey", "LGNativeCustomization",
))
native_hooks = source[source.index("static BOOL LGNativeHooksInstalled;"):source.index("// Space records are immutable snapshots:")]
fixture = r'''
#import <Foundation/Foundation.h>
#import <math.h>
#import <assert.h>
#import <objc/message.h>
#import <objc/runtime.h>
typedef NS_ENUM(NSInteger, UIUserInterfaceStyle) {
    UIUserInterfaceStyleUnspecified, UIUserInterfaceStyleLight, UIUserInterfaceStyleDark
};
static NSString *const LGAppearance = @"appearance", *const LGCustomizations = @"customizations";
@interface LGTestDefaults : NSObject
@property NSMutableDictionary *values;
+ (instancetype)standardUserDefaults;
- (NSDictionary *)dictionaryForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setObject:(id)value forKey:(NSString *)key;
@end
@implementation LGTestDefaults
+ (instancetype)standardUserDefaults {
    static LGTestDefaults *defaults;
    if (!defaults) { defaults = [self new]; defaults.values = [NSMutableDictionary new]; }
    return defaults;
}
- (NSDictionary *)dictionaryForKey:(NSString *)key { return self.values[key]; }
- (NSInteger)integerForKey:(NSString *)key { return [self.values[key] integerValue]; }
- (void)setObject:(id)value forKey:(NSString *)key { self.values[key] = value; }
@end
#define NSUserDefaults LGTestDefaults
static void LGLog(NSString *message) { (void)message; }
// No UIKit or real image decoding: exercise host getter hooks and cache fallback.
@interface UIImage : NSObject
@property NSString *filename;
+ (instancetype)imageWithContentsOfFile:(NSString *)path;
@end
@implementation UIImage
+ (instancetype)imageWithContentsOfFile:(NSString *)path {
    if ([path.lastPathComponent hasPrefix:@"missing"]) return nil;
    UIImage *image = [self new]; image.filename = path.lastPathComponent; return image;
}
@end
@interface LCAppInfo : NSObject
@property NSString *bundlePath;
@property id cachedColor;
@property id cachedColorDark;
- (NSString *)displayName;
- (UIImage *)iconIsDarkIcon:(BOOL)dark;
- (NSInteger)wrongReturnType;
- (id)wrongArgument:(id)value;
@end
@implementation LCAppInfo
- (NSString *)displayName { return @"Original"; }
- (UIImage *)iconIsDarkIcon:(BOOL)dark {
    return [UIImage imageWithContentsOfFile:dark ? @"original-dark.png" : @"original-light.png"];
}
- (NSInteger)wrongReturnType { return 0; }
- (id)wrongArgument:(id)value { return value; }
@end
'''
checks = r'''
int main(int argc, char **argv) { @autoreleasepool {
    assert(argc == 2);
    assert(LGClampedIconScale(0) == 1 && LGClampedIconScale(NAN) == 1);
    assert(LGClampedIconScale(INFINITY) == 1 && LGClampedIconScale(-1) == 1);
    assert(LGClampedIconScale(0.1) == .75 && LGClampedIconScale(9) == 1.25);
    assert(LGIconSide(100, NO, 1) == 64 && LGIconSide(200, YES, 1) == 76);
    unsigned layouts = 0;
    for (int pad = 0; pad < 2; pad++) {
        for (int width = 320; width <= 1366; width++) {
            for (int columns = 4; columns <= 5; columns++) {
                CGFloat cell = floor((width-32.)/columns), last = 0;
                for (int percent = 75; percent <= 125; percent++) {
                    CGFloat side = LGIconSide(cell, pad, percent/100.);
                    assert(side > 0 && side <= cell-8 && side >= last);
                    CGFloat left = (cell-side)/2, badgeRight = left+side+4;
                    assert(left >= 4 && badgeRight <= cell);
                    assert(side+11+18 <= side+32); // name fits the named cell
                    last = side; layouts++;
                }
            }
        }
    }
    assert(LGFooterHeight(20) >= 44 && LGFooterHeight(55) >= 67);
    NSUInteger count = LGNextTapCount(0, 0, 10);
    count = LGNextTapCount(count, 10, 10.5);
    count = LGNextTapCount(count, 10.5, 11);
    assert(count == 3); // deliberate/slower triple taps still unlock
    assert(LGNextTapCount(2, 10, 10.66) == 1); // stale tap sequence
    assert(LGNextTapCount(2, 10, 9) == 1); // clock discontinuity
    assert(LGNextTapCount(0, 10, 10.1) == 1); // reset after cancellation/mode change
    assert(LGNextTapCount(2, 10, 10.04) == 3); // rapid taps
    assert(LGPreferredAppearance() == 0);
    for (NSInteger style = -1; style <= 3; style++) {
        [NSUserDefaults.standardUserDefaults setObject:@(style) forKey:LGAppearance];
        assert(LGPreferredAppearance() == ((style == 1 || style == 2) ? style : 0));
    }
    LGEntry *a = [LGEntry new]; a.folder = @"demo.app"; a.bundleId = @"org.example.demo";
    a.url = [NSURL fileURLWithPath:@"/old/Applications/demo.app"];
    LGEntry *b = [LGEntry new]; b.folder = a.folder; b.bundleId = a.bundleId;
    b.url = [NSURL fileURLWithPath:@"/new/Applications/demo.app"];
    LGSaveCustomization(a, @{@"name":@"新名称 🐱", @"icon":@"sample.png"});
    assert([LGCustomization(b)[@"name"] isEqualToString:@"新名称 🐱"]);
    b.shared = YES; assert(LGCustomization(b).count == 0);
    b.shared = NO; b.bundleId = @"org.example.other"; assert(LGCustomization(b).count == 0);
    NSMutableDictionary *custom = [LGCustomization(a) mutableCopy];
    [custom removeObjectForKey:@"icon"]; LGSaveCustomization(a, custom);
    assert(LGCustomization(a)[@"name"] && !LGCustomization(a)[@"icon"]);
    LGSaveCustomization(a, @{}); assert(LGCustomization(a).count == 0);
    assert(!LGCustomIconURL(@"../escape.png") && !LGCustomIconURL(@"/escape.png"));
    assert(!LGCustomIconURL(@"nested/icon.png") && !LGCustomIconURL(@"icon.jpg"));
    assert(!LGCustomIconURL(@42) && !LGCustomIconURL(nil));
    assert([LGCustomIconURL(@"sample.png").path hasSuffix:@"LCGridLayout/Icons/sample.png"]);
    assert(LGValidCustomName(@"新名称 🐱") && LGValidCustomName(@"My App 2"));
    for (id name in @[@"", @"line\nbreak", @"x&pid=0", @"x#", @"x%26", @"x?", @42]) assert(!LGValidCustomName(name));
    assert(!LGValidCustomName([@"x" stringByPaddingToLength:81 withString:@"x" startingAtIndex:0]));
    assert(!LGNativeCustomizationKey(@"/tmp/Applications/demo.app", a.bundleId));
    assert(!LGNativeCustomizationKey(@"/tmp/Documents/Applications/demo.zip", a.bundleId));
    assert([LGNativeCustomizationKey(@"/tmp/Documents/Applications/demo.app", a.bundleId) isEqual:LGCustomizationKey(a)]);
    a.shared = YES;
    assert([LGNativeCustomizationKey(@"/tmp/LiveContainer/Applications/demo.app", a.bundleId) isEqual:LGCustomizationKey(a)]);
    a.shared = NO;
    assert(!LGNativeMethodMatches(NULL, NO));
    assert(!LGNativeMethodMatches(class_getInstanceMethod(LCAppInfo.class, @selector(wrongReturnType)), NO));
    assert(!LGNativeMethodMatches(class_getInstanceMethod(LCAppInfo.class, @selector(wrongArgument:)), YES));
    LGInstallNativeCustomizationHooks();
    assert(LGNativeHooksInstalled);
    IMP installed = class_getMethodImplementation(LCAppInfo.class, @selector(displayName));
    LGInstallNativeCustomizationHooks(); // no recursive/double installation
    assert(installed == class_getMethodImplementation(LCAppInfo.class, @selector(displayName)));
    NSString *root = [NSString stringWithUTF8String:argv[1]];
    NSString *path = [root stringByAppendingPathComponent:@"Documents/Applications/demo.app"];
    assert([NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]);
    NSString *plist = [path stringByAppendingPathComponent:@"Info.plist"];
    assert([@{@"CFBundleIdentifier":a.bundleId} writeToFile:plist atomically:YES]);
    NSData *originalPlist = [NSData dataWithContentsOfFile:plist];
    LCAppInfo *app = [LCAppInfo new]; app.bundlePath = path;
    assert([[app displayName] isEqual:@"Original"]);
    LGSaveCustomization(a, @{@"name":@"新名称 🐱", @"icon":@"sample.png"});
    assert([[app displayName] isEqual:@"新名称 🐱"]);
    app.cachedColor = @1; app.cachedColorDark = @2;
    UIImage *customImage = [app iconIsDarkIcon:NO];
    assert([customImage.filename isEqual:@"sample.png"]);
    assert([app iconIsDarkIcon:YES] == customImage);
    assert(!app.cachedColor && !app.cachedColorDark);
    LGSaveCustomization(a, @{@"name":@"新名称 🐱"});
    app.cachedColor = @3;
    assert([[[app iconIsDarkIcon:NO] filename] isEqual:@"original-light.png"]);
    assert([[[app iconIsDarkIcon:YES] filename] isEqual:@"original-dark.png"]);
    assert(!app.cachedColor);
    LGSaveCustomization(a, @{@"name":@"unsafe&pid=0", @"icon":@"missing.png"});
    assert([[app displayName] isEqual:@"Original"]);
    assert([[[app iconIsDarkIcon:NO] filename] isEqual:@"original-light.png"]);
    LGSaveCustomization(a, @{@"name":@"Customized"});
    LCAppInfo *staged = [LCAppInfo new]; staged.bundlePath = [root stringByAppendingPathComponent:@"Staging/demo.app"];
    assert([[staged displayName] isEqual:@"Original"]);
    LCAppInfo *moved = [LCAppInfo new]; moved.bundlePath = path;
    assert([[moved displayName] isEqual:@"Customized"]);
    moved.bundlePath = staged.bundlePath;
    assert([[moved displayName] isEqual:@"Original"]); // cached identity cannot bleed across paths
    NSString *sharedPath = [root stringByAppendingPathComponent:@"LiveContainer/Applications/demo.app"];
    assert([NSFileManager.defaultManager createDirectoryAtPath:sharedPath withIntermediateDirectories:YES attributes:nil error:nil]);
    assert([originalPlist writeToFile:[sharedPath stringByAppendingPathComponent:@"Info.plist"] atomically:YES]);
    LCAppInfo *shared = [LCAppInfo new]; shared.bundlePath = sharedPath;
    assert([[shared displayName] isEqual:@"Original"]);
    a.shared = YES; LGSaveCustomization(a, @{@"name":@"Shared"}); a.shared = NO;
    assert([[shared displayName] isEqual:@"Shared"] && [[app displayName] isEqual:@"Customized"]);
    LGSaveCustomization(a, @{});
    assert([[app displayName] isEqual:@"Original"]);
    assert([[NSData dataWithContentsOfFile:plist] isEqual:originalPlist]);
    printf("PASS: %u layout combinations; tap timing; appearance; customization isolation/reset; icon paths\n", layouts);
    printf("PASS: native getter hooks; ABI checks; local/shared identity; cached colors; restore; missing image fallback; bundle metadata unchanged\n");
} }
'''
with tempfile.TemporaryDirectory(prefix="lcgrid-tests-") as directory:
    directory = pathlib.Path(directory)
    path = directory / "regressions.m"
    path.write_text(fixture + entry + helpers + native_hooks + checks)
    binary = directory / "regressions"
    subprocess.run(["xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-fblocks", "-Wall", "-Wextra",
                    "-Werror", "-framework", "Foundation", str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary), str(directory)], check=True)
