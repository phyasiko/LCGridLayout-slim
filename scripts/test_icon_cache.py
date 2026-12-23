#!/usr/bin/env python3
"""Real Foundation/ImageIO cache + extracted binding/render pipeline with UIKit doubles.

No user preferences/cache directories are used, and no device UI claims are made.
"""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
source = (root / 'Sources/LCGridLayout.m').read_text()

def extract(start):
    begin = source.index(start)
    brace = source.index('{', begin)
    depth, end = 1, brace + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[begin:end]

# The cache block ends where the next unrelated view class (LGPassView) begins.
# Stop at the first Settings sheet pragma only to bound the slice; then trim
# everything from LGPassView onward, which is not part of the cache test.
cache_begin = source.index('#pragma mark - Final rendered icon cache')
cache_end = source.index('@interface LGPassView : UIView', cache_begin)
cache = source[cache_begin:cache_end]
entry = source[source.index('@interface LGEntry'):source.index('static NSString *LGCustomizationKey')]
pipeline = '\n'.join(extract(name) for name in [
    '- (NSString *)iconKeyForEntry:', '- (void)configureIconForEntry:',
    '- (BOOL)hasVisibleIconRequest:', '- (void)requestIconForEntry:', '- (void)generateIconForEntry:',
])
# Ensure the first-frame pipeline cannot regress to the incompatible bundle PNG.
assert 'LGFastIcon' not in source
assert 'self.icons' not in source
assert '[self syncIconAppearance]' in extract('- (void)traitCollectionDidChange:')
fixture = r'''
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <sys/stat.h>
#import <assert.h>
typedef NS_ENUM(NSInteger, UIUserInterfaceStyle) { UIUserInterfaceStyleUnspecified, UIUserInterfaceStyleLight, UIUserInterfaceStyleDark };
#define UIImageOrientationUp 0
static NSMutableArray *logs;
static void LGLog(NSString *message) { [logs addObject:message]; }
static CGImageRef LGReadRenderedPNG(NSURL *url) CF_RETURNS_RETAINED;
@class UIImage;
static UIImage *renderedImage;
static int renderCount, customReads;
static void (^duringRender)(void);
@interface UIImage : NSObject
@property(nonatomic) CGImageRef CGImage;
@property(nonatomic) NSInteger imageOrientation;
@property(nonatomic) CGFloat scale;
+ (instancetype)imageWithCGImage:(CGImageRef)image scale:(CGFloat)scale orientation:(NSInteger)orientation;
+ (instancetype)imageWithContentsOfFile:(NSString *)path;
+ (instancetype)generateIconForBundleURL:(NSURL *)url style:(NSInteger)style hasBorder:(BOOL)border;
@end
@implementation UIImage
+ (instancetype)imageWithCGImage:(CGImageRef)image scale:(CGFloat)scale orientation:(NSInteger)orientation {
    UIImage *value = [self new]; value.CGImage = CGImageRetain(image); value.scale = scale; value.imageOrientation = orientation; return value;
}
+ (instancetype)imageWithContentsOfFile:(NSString *)path {
    customReads++;
    CGImageRef image = LGReadRenderedPNG([NSURL fileURLWithPath:path]);
    if (!image) return nil;
    UIImage *value = [self imageWithCGImage:image scale:1 orientation:0]; CGImageRelease(image); return value;
}
+ (instancetype)generateIconForBundleURL:(NSURL *)url style:(NSInteger)style hasBorder:(BOOL)border {
    assert(!border && (style == 0 || style == 1)); renderCount++;
    if (duringRender) duringRender(); return renderedImage;
}
- (void)dealloc { if (_CGImage) CGImageRelease(_CGImage); }
@end
@interface UITraitCollection : NSObject
+ (instancetype)traitCollectionWithTraitsFromCollections:(NSArray *)traits;
+ (instancetype)traitCollectionWithUserInterfaceStyle:(NSInteger)style;
- (void)performAsCurrentTraitCollection:(void (^)(void))block;
@end
@implementation UITraitCollection
+ (instancetype)traitCollectionWithTraitsFromCollections:(NSArray *)traits { return [self new]; }
+ (instancetype)traitCollectionWithUserInterfaceStyle:(NSInteger)style { return [self new]; }
- (void)performAsCurrentTraitCollection:(void (^)(void))block { block(); }
@end
@interface TestScreen : NSObject
@property CGFloat scale;
@end
@implementation TestScreen
@end
@interface TestWindow : NSObject
@property TestScreen *screen;
@end
@implementation TestWindow
@end
@interface TestView : NSObject
@property TestWindow *window;
@end
@implementation TestView
@end
@interface TestImageView : NSObject
@property UIImage *image;
@end
@implementation TestImageView
@end
@interface LGCell : NSObject
@property TestImageView *icon;
@property NSString *representedEntryKey;
@property NSString *requestedIconKey;
@property NSString *displayedIconKey;
@property int updates;
@property int placeholders;
@property BOOL animated;
- (void)lgShowPlaceholder;
- (void)lgShowIcon:(UIImage *)image animated:(BOOL)animated;
@end
@implementation LGCell
- (instancetype)init { if ((self = [super init])) _icon = [TestImageView new]; return self; }
- (void)lgShowPlaceholder { self.icon.image = nil; self.displayedIconKey = nil; self.placeholders++; }
- (void)lgShowIcon:(UIImage *)image animated:(BOOL)animated { self.icon.image = image; self.updates++; self.animated = animated; }
@end
@interface UICollectionView : NSObject
@property NSArray<LGCell *> *visibleCells;
@end
@implementation UICollectionView
@end
'''
controller = r'''
static NSDictionary *customization;
static NSURL *customDirectory;
static NSDictionary *LGCustomization(LGEntry *entry) { return customization ?: @{}; }
static NSURL *LGCustomIconURL(id filename) { return [filename isKindOfClass:NSString.class] ? [customDirectory URLByAppendingPathComponent:filename] : nil; }
static NSDictionary *LGPlist(NSURL *url) { return [NSDictionary dictionaryWithContentsOfURL:url]; }
@interface TestGrid : NSObject
@property TestView *view;
@property UITraitCollection *traitCollection;
@property NSInteger style;
@property BOOL nativeMode;
@property BOOL onAppsTab;
@property NSMutableSet *pendingIcons;
@property NSMutableSet *failedIcons;
@property NSMutableArray *iconQueue;
@property NSDictionary<NSString *, LGEntry *> *allEntriesByKey;
@property NSDictionary<NSString *, UICollectionView *> *spaceCollections;
- (NSString *)iconRenderingContext;
- (UIUserInterfaceStyle)iconStyle;
- (NSString *)iconKeyForEntry:(LGEntry *)entry;
- (void)configureIconForEntry:(LGEntry *)entry cell:(LGCell *)cell;
- (void)requestIconForEntry:(LGEntry *)entry key:(NSString *)key;
- (void)refreshVisibleIcons;
- (void)scheduleNextIcon;
@end
@implementation TestGrid
- (instancetype)init {
    if ((self = [super init])) {
        _view = [TestView new]; _view.window = [TestWindow new]; _view.window.screen = [TestScreen new]; _view.window.screen.scale = 3;
        _traitCollection = [UITraitCollection new]; _style = UIUserInterfaceStyleLight; _onAppsTab = YES;
        _pendingIcons = [NSMutableSet new]; _failedIcons = [NSMutableSet new]; _iconQueue = [NSMutableArray new];
    } return self;
}
- (NSString *)iconRenderingContext { return self.style ? @"test-ios-LC-build" : nil; }
- (UIUserInterfaceStyle)iconStyle { return self.style; }
- (void)scheduleNextIcon {} // Tests advance the extracted renderer deterministically.
- (void)refreshVisibleIcons {
    for (UICollectionView *collection in self.spaceCollections.allValues) for (LGCell *cell in collection.visibleCells) {
        LGEntry *entry = self.allEntriesByKey[cell.representedEntryKey];
        if (entry) [self configureIconForEntry:entry cell:cell];
    }
}
'''
checks = r'''
static LGRenderedIconCache *testCache;
static UIImage *makeImage(size_t width, size_t height, CGFloat red) {
    CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, width*4, color, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    // Keep a transparent edge so the PNG round-trip covers the reported border area.
    CGContextSetRGBFillColor(context, red, 0, 0, 0.5); CGContextFillRect(context, CGRectMake(1, 0, width-1, height));
    CGImageRef pixels = CGBitmapContextCreateImage(context);
    UIImage *image = [UIImage imageWithCGImage:pixels scale:3 orientation:0];
    CGImageRelease(pixels); CGContextRelease(context); CGColorSpaceRelease(color); return image;
}
static NSData *imageBytes(CGImageRef image) {
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    NSMutableData *data = [NSMutableData dataWithLength:width*height*4];
    CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(data.mutableBytes, width, height, 8, width*4, color, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(context, CGRectMake(0,0,width,height), image);
    CGContextRelease(context); CGColorSpaceRelease(color); return data;
}
static void drainDisk(void) { dispatch_sync(testCache.ioQueue, ^{}); }
static void renderNext(TestGrid *grid) {
    NSDictionary *request = grid.iconQueue.firstObject; assert(request);
    [grid.iconQueue removeObjectAtIndex:0]; [grid generateIconForEntry:request[@"entry"] key:request[@"key"]];
}
int main(int argc, char **argv) { @autoreleasepool {
    assert(argc == 2); logs = [NSMutableArray new];
    NSURL *root = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
    NSURL *cacheDir = [root URLByAppendingPathComponent:@"cache" isDirectory:YES];
    customDirectory = [root URLByAppendingPathComponent:@"custom" isDirectory:YES];
    NSURL *app = [root URLByAppendingPathComponent:@"Test.app" isDirectory:YES];
    assert([NSFileManager.defaultManager createDirectoryAtURL:app withIntermediateDirectories:YES attributes:nil error:nil]);
    NSDictionary *info = @{@"CFBundleVersion":@"1", @"CFBundleShortVersionString":@"1.0", @"CFBundleIcons":@{@"CFBundlePrimaryIcon":@{@"CFBundleIconFiles":@[@"unusual-logo"]}}};
    assert([info writeToURL:[app URLByAppendingPathComponent:@"Info.plist"] atomically:YES]);
    NSURL *car = [app URLByAppendingPathComponent:@"Assets.car"];
    assert([[@"asset-v1" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:car atomically:YES]);
    NSDictionary *metadata = LGIconMetadata(info);
    NSString *revision = LGIconResourceRevision(app, metadata);
    assert([revision isEqual:LGIconResourceRevision(app, metadata)]);
    // Host caches/state and bundle timestamps must not bust the grid cache every launch.
    for (NSString *name in @[@"LCAppIconLight.png", @"LCAppIconDark.png", @"LCAppInfo.plist"]) {
        assert([[@"host-state" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:[app URLByAppendingPathComponent:name] atomically:YES]);
    }
    assert([revision isEqual:LGIconResourceRevision(app, metadata)]);
    assert([[@"new-png" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:[app URLByAppendingPathComponent:@"unusual-logo.png"] atomically:YES]);
    assert(![revision isEqual:LGIconResourceRevision(app, metadata)]);
    revision = LGIconResourceRevision(app, metadata);
    assert([[@"asset-v2-longer" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:car atomically:YES]);
    assert(![revision isEqual:LGIconResourceRevision(app, metadata)]);
    NSString *light = LGRenderedIconKey(@"local:app:folder", @"rev", 1, 3, @"", @"os-lc");
    assert(![light isEqual:LGRenderedIconKey(@"local:app:folder", @"rev", 2, 3, @"", @"os-lc")]);
    for (NSString *variant in @[
        LGRenderedIconKey(@"shared:app:folder", @"rev", 1, 3, @"", @"os-lc"),
        LGRenderedIconKey(@"local:app:folder", @"new", 1, 3, @"", @"os-lc"),
        LGRenderedIconKey(@"local:app:folder", @"rev", 1, 2, @"", @"os-lc"),
        LGRenderedIconKey(@"local:app:folder", @"rev", 1, 3, @"photo", @"os-lc"),
        LGRenderedIconKey(@"local:app:folder", @"rev", 1, 3, @"", @"updated-os-lc")]) assert(![variant isEqual:light]);
    assert(!LGRenderedIconKey(@"id", @"rev", 0, 3, @"", @"env"));
    assert(!LGRenderedIconURL(cacheDir, @"../outside") && !LGRenderedIconURL(cacheDir, @""));
    assert(LGResolvedIconStyle(0,0,0) == 0 && LGResolvedIconStyle(0,0,2) == 2);
    assert(LGResolvedIconStyle(1,2,2) == 1 && LGResolvedIconStyle(2,1,1) == 2);
    testCache = [[LGRenderedIconCache alloc] initWithDirectory:cacheDir];
    Method shared = class_getClassMethod(LGRenderedIconCache.class, @selector(shared));
    method_setImplementation(shared, imp_implementationWithBlock(^id(id cls) { return testCache; }));
    renderedImage = makeImage(32, 32, 1);
    LGEntry *entry = [LGEntry new]; entry.url = app; entry.bundleId = @"app"; entry.folder = @"Test.app"; entry.iconMetadata = metadata;
    TestGrid *grid = [TestGrid new]; grid.allEntriesByKey = @{LGCustomizationKey(entry):entry};
    LGCell *cell = [LGCell new]; UICollectionView *collection = [UICollectionView new]; collection.visibleCells = @[cell]; grid.spaceCollections = @{@"home":collection};
    grid.style = 0; [grid configureIconForEntry:entry cell:cell];
    assert(!cell.icon.image && grid.iconQueue.count == 0); // unresolved traits never assume light
    grid.style = 1; [grid configureIconForEntry:entry cell:cell];
    assert(!cell.icon.image && grid.iconQueue.count == 1 && renderCount == 0 && customReads == 0);
    NSString *firstKey = cell.requestedIconKey;
    renderNext(grid); drainDisk();
    assert(cell.icon.image == renderedImage && renderCount == 1 && cell.animated);
    int updates = cell.updates;
    [grid configureIconForEntry:entry cell:cell];
    assert(cell.updates == updates && grid.iconQueue.count == 0 && renderCount == 1);
    LGCell *rebuilt = [LGCell new]; [grid configureIconForEntry:entry cell:rebuilt];
    assert(rebuilt.icon.image == renderedImage && !rebuilt.animated && renderCount == 1); // shared memory after overlay rebuild
    testCache = [[LGRenderedIconCache alloc] initWithDirectory:cacheDir]; // fresh process-like memory, same disk
    LGEntry *fresh = [LGEntry new]; fresh.url = app; fresh.bundleId = entry.bundleId; fresh.folder = entry.folder;
    fresh.iconMetadata = LGIconMetadata([NSDictionary dictionaryWithContentsOfURL:[app URLByAppendingPathComponent:@"Info.plist"]]);
    entry = fresh; grid.allEntriesByKey = @{LGCustomizationKey(entry):entry};
    LGCell *cold = [LGCell new]; collection.visibleCells = @[cold]; [grid configureIconForEntry:entry cell:cold];
    assert(cold.icon.image && !cold.animated && grid.iconQueue.count == 0 && renderCount == 1);
    assert(CGImageGetWidth(cold.icon.image.CGImage) == 32);
    assert([imageBytes(cold.icon.image.CGImage) isEqual:imageBytes(renderedImage.CGImage)]);
    // Independent dark cache; do not clear a correct existing image while it is prepared.
    UIImage *old = cold.icon.image; grid.style = 2; [grid configureIconForEntry:entry cell:cold];
    assert(cold.icon.image == old && grid.iconQueue.count == 1);
    renderNext(grid); drainDisk(); assert(renderCount == 2 && ![firstKey isEqual:cold.displayedIconKey]);
    grid.style = 1; [grid configureIconForEntry:entry cell:cold]; assert(renderCount == 2 && grid.iconQueue.count == 0);
    // Malformed PNG is rejected and replaced atomically, without using raw bundle art.
    drainDisk(); [testCache.memory removeAllObjects];
    NSURL *cached = LGRenderedIconURL(cacheDir, firstKey);
    assert([[@"invalid PNG" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:cached atomically:YES]);
    LGCell *bad = [LGCell new]; collection.visibleCells = @[bad]; [grid configureIconForEntry:entry cell:bad];
    assert(!bad.icon.image && grid.iconQueue.count == 1); renderNext(grid); drainDisk();
    CGImageRef repaired = LGReadRenderedPNG(cached); assert(repaired); CGImageRelease(repaired);
    // Explicit custom photos win, changes invalidate by UUID/file metadata, restore reuses the original.
    UIImage *photo = makeImage(16,16,0);
    assert(LGWriteRenderedPNG(photo.CGImage, [customDirectory URLByAppendingPathComponent:@"photo.png"]));
    customization = @{@"icon":@"photo.png"}; [grid configureIconForEntry:entry cell:bad];
    assert(CGImageGetWidth(bad.icon.image.CGImage) == 16 && grid.iconQueue.count == 0);
    NSString *photoKey = bad.displayedIconKey;
    assert(LGWriteRenderedPNG(renderedImage.CGImage, [customDirectory URLByAppendingPathComponent:@"photo.png"]));
    [grid configureIconForEntry:entry cell:bad]; assert(![photoKey isEqual:bad.displayedIconKey]);
    customization = nil; [grid configureIconForEntry:entry cell:bad]; assert([firstKey isEqual:bad.displayedIconKey]);
    // Simulate an update: no old fingerprint survives entry refresh; stale queued style is dropped.
    NSMutableDictionary *updated = [info mutableCopy]; updated[@"CFBundleVersion"] = @"2";
    assert([updated writeToURL:[app URLByAppendingPathComponent:@"Info.plist"] atomically:YES]);
    entry.iconMetadata = LGIconMetadata(updated); entry.iconRevision = nil;
    [grid configureIconForEntry:entry cell:bad]; assert(grid.iconQueue.count == 1);
    grid.style = 2; [grid configureIconForEntry:entry cell:bad];
    int before = renderCount; renderNext(grid); assert(renderCount == before); // old light request discarded
    // Change appearance inside the provider; the old completion cannot replace/relabel the current image.
    duringRender = ^{ grid.style = 1; [grid configureIconForEntry:entry cell:bad]; };
    renderNext(grid); duringRender = nil;
    assert([bad.displayedIconKey isEqual:firstKey]);
    renderNext(grid); drainDisk(); assert(![bad.displayedIconKey isEqual:firstKey]);
    assert(LGIconRequestMatches(bad.displayedIconKey, [grid iconKeyForEntry:entry]));
    // A custom image chosen during an in-flight theme render must win immediately.
    assert([[@"asset-v3" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:car atomically:YES]);
    entry.iconRevision = nil; [grid configureIconForEntry:entry cell:bad];
    duringRender = ^{ customization = @{@"icon":@"photo.png"}; [grid configureIconForEntry:entry cell:bad]; };
    renderNext(grid); duringRender = nil;
    assert(LGIconRequestMatches(bad.displayedIconKey, [grid iconKeyForEntry:entry]) && grid.iconQueue.count == 0);
    // Missing custom file safely renders the final native icon; failure does not
    // clear an already shown image or spin through the renderer on every layout.
    customization = @{@"icon":@"missing.png"}; [grid configureIconForEntry:entry cell:bad];
    old = bad.icon.image; UIImage *available = renderedImage; renderedImage = nil;
    renderNext(grid); before = renderCount; [grid configureIconForEntry:entry cell:bad];
    assert(bad.icon.image == old && grid.iconQueue.count == 0 && renderCount == before);
    [grid.failedIcons removeAllObjects]; renderedImage = available;
    [grid configureIconForEntry:entry cell:bad]; renderNext(grid); drainDisk();
    assert(LGIconRequestMatches(bad.displayedIconKey, [grid iconKeyForEntry:entry]));
    // Capacity trimming touches only flat, valid plugin filenames; never follow symlinks.
    NSURL *trim = [root URLByAppendingPathComponent:@"trim"];
    for (int i = 0; i < 6; i++) assert(LGWriteRenderedPNG(photo.CGImage, LGRenderedIconURL(trim, LGIconDigest(@[@(i)]))));
    NSURL *sentinel = [trim URLByAppendingPathComponent:@"keep.txt"];
    assert([[@"keep" dataUsingEncoding:NSUTF8StringEncoding] writeToURL:sentinel atomically:YES]);
    NSURL *link = LGRenderedIconURL(trim, LGIconDigest(@[@"symlink"]));
    assert([NSFileManager.defaultManager createSymbolicLinkAtPath:link.path withDestinationPath:cached.path error:nil]);
    assert(!LGReadRenderedPNG(link));
    LGTrimRenderedIcons(trim, 2, 64*1024*1024);
    NSUInteger pngs = 0;
    for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:trim includingPropertiesForKeys:nil options:0 error:nil]) {
        struct stat value; lstat(url.fileSystemRepresentation, &value);
        if (S_ISREG(value.st_mode) && [url.pathExtension isEqual:@"png"]) pngs++;
    }
    assert(pngs == 2 && [NSFileManager.defaultManager fileExistsAtPath:sentinel.path] && [NSFileManager.defaultManager fileExistsAtPath:cached.path]);
    LGTrimRenderedIcons(trim, 512, 0);
    assert([NSFileManager.defaultManager contentsOfDirectoryAtPath:trim.path error:nil].count == 2); // sentinel + symlink
    UIImage *oversized = makeImage(1025,1,1);
    NSURL *oversizeURL = [root URLByAppendingPathComponent:@"large.png"];
    assert(LGWriteRenderedPNG(oversized.CGImage, oversizeURL) && !LGReadRenderedPNG(oversizeURL));
    drainDisk();
    puts("PASS: actual PNG cache IO and bounds; source fingerprints; light/dark/scale/environment keys; extracted binding/render pipeline: cold disk hit without raw PNG or regeneration, shared memory, custom/reset/update, corrupt cache, unknown traits and stale callbacks. Device pixels/animations NOT tested.");
} }
'''
with tempfile.TemporaryDirectory(prefix='lcgrid-icon-tests-') as directory:
    directory = pathlib.Path(directory)
    path = directory/'icons.m'
    path.write_text('\n'.join([fixture, entry, extract('static NSString *LGCustomizationKey('), cache, controller, pipeline, '@end', checks]))
    binary = directory/'icons'
    subprocess.run(['xcrun','--sdk','macosx','clang','-fobjc-arc','-fblocks','-Wall','-Wextra',
        '-Wno-unused-parameter','-Werror','-framework','Foundation','-framework','CoreGraphics','-framework','ImageIO',str(path),'-o',str(binary)], check=True)
    subprocess.run([str(binary),str(directory)],check=True)
