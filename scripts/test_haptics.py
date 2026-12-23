#!/usr/bin/env python3
"""Exercise the real haptic controller against deterministic API doubles, not hardware."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
source = (root / 'Sources/LCGridLayout.m').read_text()
controller = source[source.index('@interface LGHaptics'):source.index('static void LGInteractionFeedback(')]
fixture = r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <assert.h>
static NSMutableArray *messages;
static void LGLog(NSString *message) { [messages addObject:message]; }
static double now = 1;
static CFTimeInterval CACurrentMediaTime(void) { return now; }
@interface UIView : NSObject
@property id window;
@end
@implementation UIView
@end
#define UIApplicationStateActive 0
@interface UIApplication : NSObject
@property NSInteger applicationState;
+ (instancetype)sharedApplication;
@end
@implementation UIApplication
+ (instancetype)sharedApplication { static id app; if (!app) app = [self new]; return app; }
@end
@interface UIDevice : NSObject
+ (instancetype)currentDevice;
- (NSString *)systemVersion;
@end
@implementation UIDevice
+ (instancetype)currentDevice { return [self new]; }
- (NSString *)systemVersion { return @"test-double"; }
@end
static int systemPulses, boundGenerators;
#define UIImpactFeedbackStyleHeavy 2
@interface UIImpactFeedbackGenerator : NSObject
+ (instancetype)feedbackGeneratorWithStyle:(NSInteger)style forView:(UIView *)view;
- (instancetype)initWithStyle:(NSInteger)style;
- (void)prepare;
- (void)impactOccurredWithIntensity:(double)intensity;
@end
@implementation UIImpactFeedbackGenerator
+ (instancetype)feedbackGeneratorWithStyle:(NSInteger)style forView:(UIView *)view { boundGenerators++; return [self new]; }
- (instancetype)initWithStyle:(NSInteger)style { return [super init]; }
- (void)prepare {}
- (void)impactOccurredWithIntensity:(double)intensity { assert(intensity == 1); systemPulses++; }
@end
#define CHHapticEventTypeHapticTransient @"transient"
#define CHHapticEventParameterIDHapticIntensity @"intensity"
#define CHHapticEventParameterIDHapticSharpness @"sharpness"
#define CHHapticTimeImmediate 0
@interface CHHapticEventParameter : NSObject
- (instancetype)initWithParameterID:(NSString *)key value:(double)value;
@end
@implementation CHHapticEventParameter
- (instancetype)initWithParameterID:(NSString *)key value:(double)value { return [super init]; }
@end
@interface CHHapticEvent : NSObject
- (instancetype)initWithEventType:(NSString *)type parameters:(NSArray *)parameters relativeTime:(double)time;
@end
@implementation CHHapticEvent
- (instancetype)initWithEventType:(NSString *)type parameters:(NSArray *)parameters relativeTime:(double)time { return [super init]; }
@end
@interface CHHapticPattern : NSObject
- (instancetype)initWithEvents:(NSArray *)events parameters:(NSArray *)parameters error:(NSError **)error;
@end
@implementation CHHapticPattern
- (instancetype)initWithEvents:(NSArray *)events parameters:(NSArray *)parameters error:(NSError **)error { return [super init]; }
@end
@protocol CHHapticPatternPlayer <NSObject>
- (BOOL)startAtTime:(double)time error:(NSError **)error;
@end
static int starts, players, pulses;
static BOOL supported = YES, failInit, failPlayer, failPlay;
static void (^pendingStart)(NSError *);
static NSError *testError(void) { return [NSError errorWithDomain:@"test" code:99 userInfo:nil]; }
@interface LGFakePlayer : NSObject <CHHapticPatternPlayer>
@end
@implementation LGFakePlayer
- (BOOL)startAtTime:(double)time error:(NSError **)error {
    if (failPlay) { *error = testError(); return NO; }
    pulses++; return YES;
}
@end
@interface LGCapabilities : NSObject
- (BOOL)supportsHaptics;
@end
@implementation LGCapabilities
- (BOOL)supportsHaptics { return supported; }
@end
typedef NSInteger CHHapticEngineStoppedReason;
@interface CHHapticEngine : NSObject
@property BOOL playsHapticsOnly;
@property BOOL autoShutdownEnabled;
@property(copy) void (^stoppedHandler)(CHHapticEngineStoppedReason);
@property(copy) void (^resetHandler)(void);
+ (LGCapabilities *)capabilitiesForHardware;
- (instancetype)initAndReturnError:(NSError **)error;
- (id<CHHapticPatternPlayer>)createPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)error;
- (void)startWithCompletionHandler:(void (^)(NSError *))completion;
@end
@implementation CHHapticEngine
+ (LGCapabilities *)capabilitiesForHardware { return [LGCapabilities new]; }
- (instancetype)initAndReturnError:(NSError **)error {
    if (failInit) { *error = testError(); return nil; } return [super init];
}
- (id<CHHapticPatternPlayer>)createPlayerWithPattern:(CHHapticPattern *)pattern error:(NSError **)error {
    if (failPlayer) { *error = testError(); return nil; } players++; return [LGFakePlayer new];
}
- (void)startWithCompletionHandler:(void (^)(NSError *))completion { starts++; pendingStart = completion; }
@end
static void drain(void) {
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}
static void finishStart(NSError *error) {
    assert(pendingStart); void (^completion)(NSError *) = pendingStart;
    pendingStart = nil; completion(error); drain();
}
'''
checks = r'''
int main(void) { @autoreleasepool {
    messages = [NSMutableArray new];
    UIView *view = [UIView new]; view.window = @1;
    LGHaptics *h = [LGHaptics new];
    [h playInView:view systemOnly:NO completion:nil];
    assert(h.starting && starts == 1 && pulses == 0);
    assert(h.engine.playsHapticsOnly && h.engine.autoShutdownEnabled);
    [h playInView:view systemOnly:NO completion:nil];
    assert(starts == 1); // coalesce overlapping requests
    finishStart(nil);
    assert(h.ready && !h.starting && pulses == 1 && players == 1);
    [h playInView:view systemOnly:NO completion:nil];
    assert(pulses == 2 && players == 1 && starts == 1);
    h.engine.stoppedHandler(3); drain(); assert(!h.ready);
    [h playInView:view systemOnly:NO completion:nil]; finishStart(nil);
    assert(pulses == 3 && starts == 2);
    h.engine.resetHandler(); drain(); assert(!h.ready && !h.player);
    [h playInView:view systemOnly:NO completion:nil]; finishStart(nil);
    assert(pulses == 4 && players == 2);
    h.engine.stoppedHandler(1); drain();
    [h playInView:view systemOnly:NO completion:nil]; finishStart(testError());
    assert(!h.ready && !h.player && systemPulses == 1);
    [h playInView:view systemOnly:NO completion:nil]; finishStart(nil);
    assert(h.ready && pulses == 5);
    failPlay = YES;
    [h playInView:view systemOnly:NO completion:nil];
    assert(!h.ready && !h.player && systemPulses == 2); failPlay = NO;
    failPlayer = YES;
    [h playInView:view systemOnly:NO completion:nil]; finishStart(nil);
    assert(!h.ready && !h.player && systemPulses == 3); failPlayer = NO;
    [h playInView:view systemOnly:NO completion:nil];
    now += .6; finishStart(nil); assert(pulses == 5); // expired pulse is not played
    [h playInView:view systemOnly:NO completion:nil]; assert(pulses == 6);
    UIApplication.sharedApplication.applicationState = 1;
    [h playInView:view systemOnly:NO completion:nil]; assert(pulses == 6);
    UIApplication.sharedApplication.applicationState = 0;
    h.engine.stoppedHandler(2); drain();
    [h playInView:view systemOnly:NO completion:nil];
    view.window = nil; finishStart(nil); assert(pulses == 6);
    view.window = @1;
    LGHaptics *unsupported = [LGHaptics new]; supported = NO;
    [unsupported playInView:view systemOnly:NO completion:nil];
    assert(!unsupported.engine && systemPulses == 4); supported = YES;
    failInit = YES;
    [unsupported playInView:view systemOnly:NO completion:nil];
    assert(!unsupported.engine && systemPulses == 5); failInit = NO;
    [h playInView:view systemOnly:YES completion:nil];
    assert(systemPulses == 6 && boundGenerators == 1); // retained view-bound UIKit generator
    assert([[messages componentsJoinedByString:@"\n"] containsString:@"start failed: test/99"]);
    puts("PASS: haptic controller state with API doubles; async start, coalescing, idle/reset recovery, errors/fallback, expiry, foreground/view guards. Physical vibration NOT tested.");
} }
'''
with tempfile.TemporaryDirectory(prefix='lcgrid-haptics-') as directory:
    directory = pathlib.Path(directory)
    path = directory / 'haptics.m'
    path.write_text(fixture + controller + checks)
    binary = directory / 'haptics'
    subprocess.run(['xcrun', '--sdk', 'macosx', 'clang', '-fobjc-arc', '-fblocks', '-Wall', '-Wextra',
                    '-Wno-unused-parameter', '-Werror', '-framework', 'Foundation', str(path), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
