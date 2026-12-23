#!/usr/bin/env python3
"""Run the source's space model on Foundation; no UIKit or device gesture claims."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parent.parent
source = (root / 'Sources/LCGridLayout.m').read_text()
helpers = source[source.index('// Space records are immutable snapshots:'):source.index('static NSUInteger LGCountAmbiguous,')]
fixture = r'''
#import <Foundation/Foundation.h>
#import <assert.h>
static NSString *const LGHomeSpace = @"home";
'''
checks = r'''
static NSDictionary *page(NSString *name, NSArray *apps) { return @{@"id":name, @"apps":apps}; }
static void verify(NSArray *pages, NSArray *known) {
    assert(pages.count >= 1 && pages.count <= 5);
    NSUInteger home = LGSpaceIndex(pages, LGHomeSpace);
    assert(home != NSNotFound && home <= 2 && pages.count-home-1 <= 2);
    NSMutableSet *apps = [NSMutableSet new], *ids = [NSMutableSet new];
    for (NSDictionary *p in pages) {
        assert(![ids containsObject:p[@"id"]]); [ids addObject:p[@"id"]];
        assert([p[@"apps"] count] || [p[@"id"] isEqual:LGHomeSpace]);
        for (NSString *key in p[@"apps"]) { assert(![apps containsObject:key]); [apps addObject:key]; }
    }
    assert([apps isEqual:[NSSet setWithArray:known]]);
}
static uint32_t seed = 0x895422;
static uint32_t next(void) { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed; }
int main(void) { @autoreleasepool {
    NSArray *known = @[@"a", @"b", @"c", @"d", @"e", @"hidden"];
    NSArray *initial = LGNormalizeSpaces(nil, known);
    verify(initial, known);
    assert([initial isEqual:@[page(@"home", known)]]); // preserve migration order
    assert([LGNormalizeSpaces(@42, @[]) isEqual:@[page(@"home", @[])]]);
    NSArray *pages = LGTransferSpaceApp(initial, @"a", @"home", -1, @"L1");
    pages = LGTransferSpaceApp(pages, @"b", @"home", -1, @"ignored");
    pages = LGTransferSpaceApp(pages, @"b", @"L1", -1, @"L2");
    pages = LGTransferSpaceApp(pages, @"c", @"home", 1, @"R1");
    pages = LGTransferSpaceApp(pages, @"d", @"home", 1, @"ignored");
    pages = LGTransferSpaceApp(pages, @"d", @"R1", 1, @"R2");
    verify(pages, known);
    assert(([[pages valueForKey:@"id"] isEqual:@[@"L2", @"L1", @"home", @"R1", @"R2"]]));
    assert(!LGCanExtendSpace(pages, -1) && !LGCanExtendSpace(pages, 1));
    assert(LGTransferSpaceApp(pages, @"b", @"L2", -1, @"L3") == pages);
    assert(LGTransferSpaceApp(pages, @"d", @"R2", 1, @"R3") == pages);
    assert(LGTransferSpaceApp(pages, @"a", @"home", 1, @"wrong-source") == pages);
    assert(LGTransferSpaceApp(pages, @"a", @"L1", 0, @"invalid") == pages);
    assert(LGMoveSpaceApp(pages, @"missing", @"home", 0) == pages);
    assert(LGMoveSpaceApp(pages, @"a", @"missing", 0) == pages);
    NSArray *snapshot = pages;
    NSData *before = [NSPropertyListSerialization dataWithPropertyList:snapshot format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    pages = LGMoveSpaceApp(pages, @"b", @"L1", 0);
    assert(pages.count == 5 && [pages[0][@"apps"] count] == 0); // defer deletion while dragging
    pages = LGNormalizeSpaces(pages, known);
    assert(pages.count == 4 && LGSpaceIndex(pages, @"L2") == NSNotFound);
    assert([[NSPropertyListSerialization dataWithPropertyList:snapshot format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] isEqual:before]);
    pages = snapshot; verify(pages, known); // cancellation restores all pages/order
    NSArray *only = LGNormalizeSpaces(nil, @[@"one"]);
    only = LGTransferSpaceApp(only, @"one", @"home", 1, @"right");
    only = LGNormalizeSpaces(only, @[@"one"]);
    assert(only.count == 2 && [only[0][@"apps"] count] == 0); // empty home survives
    only = LGNormalizeSpaces(only, @[]);
    assert([only isEqual:@[page(@"home", @[])]]); // uninstall last app removes extension
    pages = LGMoveSpaceApp(pages, @"hidden", @"R2", 0);
    pages = LGNormalizeSpaces(pages, known); // locked apps stay in the full inventory
    assert(LGSpaceContainingApp(pages, @"hidden") == LGSpaceIndex(pages, @"R2"));
    NSArray *changed = @[@"a", @"b", @"d", @"e", @"hidden", @"installed"];
    pages = LGNormalizeSpaces(pages, changed);
    verify(pages, changed);
    assert(LGSpaceIndex(pages, @"R1") == NSNotFound);
    assert(LGSpaceContainingApp(pages, @"installed") == LGSpaceIndex(pages, LGHomeSpace));
    NSArray *bad = @[@42, NSNull.null, page(@"L3", @[@"a", @"a"]), page(@"L2", @[@"b"]),
        page(@"L1", @[@"c"]), page(@"home", @[@"d"]), page(@"home", @[@"e"]),
        page(@"R1", @[@"e"]), page(@"R2", @[@"hidden"]), page(@"R3", @[@"gone"]),
        @{@"id":@1, @"apps":known}, @{@"id":@"bad", @"apps":@1}, page(@"search", known)];
    pages = LGNormalizeSpaces(bad, known); verify(pages, known);
    assert(LGSpaceIndex(pages, @"L3") == NSNotFound);
    assert(LGSpaceContainingApp(pages, @"a") == LGSpaceIndex(pages, LGHomeSpace));
    assert(LGDragEdge(0, 50, 320, 600) == -1 && LGDragEdge(319, 50, 320, 600) == 1);
    assert(LGDragEdge(28, 50, 320, 600) == 0 && LGDragEdge(292, 50, 320, 600) == 0);
    assert(LGDragEdge(2, -1, 320, 600) == 0 && LGDragEdge(319, 601, 320, 600) == 0);
    assert(LGDragEdge(-25, 50, 320, 600) == 0 && LGDragEdge(345, 50, 320, 600) == 0);
    assert(LGDragEdge(0, 50, 0, 600) == 0);
    NSMutableArray *many = [NSMutableArray new];
    for (int i = 0; i < 40; i++) [many addObject:[NSString stringWithFormat:@"app-%d", i]];
    pages = LGNormalizeSpaces(nil, many);
    for (NSUInteger i = 0; i < 20000; i++) { @autoreleasepool {
        NSArray *original = pages;
        NSString *key = many[next() % many.count];
        NSUInteger from = LGSpaceContainingApp(pages, key);
        if (next() % 2) {
            pages = LGTransferSpaceApp(pages, key, pages[from][@"id"], next() % 2 ? 1 : -1,
                [NSString stringWithFormat:@"page-%lu", (unsigned long)i]);
        } else {
            NSDictionary *target = pages[next() % pages.count];
            pages = LGMoveSpaceApp(pages, key, target[@"id"], next() % ([target[@"apps"] count]+1));
        }
        if (next() % 4 == 0) pages = original; // cancel a quarter of all gestures
        pages = LGNormalizeSpaces(pages, many);
        verify(pages, many);
        assert([LGNormalizeSpaces(pages, many) isEqual:pages]); // normalization is stable
        if (i % 100 == 0) {
            NSData *data = [NSPropertyListSerialization dataWithPropertyList:pages format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
            pages = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:nil];
            verify(pages, many);
        }
    } }
    puts("PASS: space migration/order, 2+home+2 limit, cross-page transfer, deferred empty-page deletion, cancellation snapshots, hidden/install/uninstall retention, corrupt storage repair, edge bounds, 20000 randomized moves and persistence round trips. Device gestures NOT tested.");
} }
'''
with tempfile.TemporaryDirectory(prefix='lcgrid-spaces-') as directory:
    directory = pathlib.Path(directory)
    path = directory/'spaces.m'; path.write_text(fixture + helpers + checks)
    binary = directory/'spaces'
    subprocess.run(['xcrun','--sdk','macosx','clang','-fobjc-arc','-fblocks','-Wall','-Wextra',
                    '-Wno-unused-parameter','-Werror','-framework','Foundation',str(path),'-o',str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
