#import <Foundation/Foundation.h>
#import "../platform/ios/runtime/CangHuiNativeSceneRange.h"

typedef struct {
    NSInteger clipDepth;
    NSUInteger drawableWidth;
    NSUInteger drawableHeight;
} SceneRangeState;

static NSRange sceneDynamicRange(NSArray *commands, NSUInteger staticCount) {
    NSUInteger start = CangHuiSceneStaticPrefixEnd(commands.count, staticCount);
    return NSMakeRange(start, commands.count - start);
}

static BOOL sceneClipPushesBalance(NSArray *commands) {
    NSInteger depth = 0;
    for (NSDictionary *command in commands) {
        if ([command[@"kind"] isEqualToString:@"clip.push"]) {
            depth += 1;
        } else if ([command[@"kind"] isEqualToString:@"clip.pop"]) {
            if (depth <= 0) { return NO; }
            depth -= 1;
        }
    }
    return depth == 0;
}

static BOOL sceneBlitMatches(SceneRangeState state) {
    return CangHuiSceneBlitDimensionsMatch(
        state.drawableWidth, state.drawableHeight,
        state.drawableWidth, state.drawableHeight);
}

int main(void) {
    @autoreleasepool {
        NSArray *commands = @[
            @{@"kind": @"scene.begin"},
            @{@"kind": @"clip.push"},
            @{@"kind": @"paint.fill"},
            @{@"kind": @"clip.pop"},
            @{@"kind": @"text"},
        ];
        NSRange dynamic = sceneDynamicRange(commands, 3);
        if (dynamic.location != 4 || dynamic.length != 1) { return 1; }
        NSArray *staticCommands = @[
            @{@"kind": @"clip.push"},
            @{@"kind": @"paint.fill"},
            @{@"kind": @"clip.pop"},
        ];
        if (!sceneClipPushesBalance(staticCommands)) { return 2; }
        if (CangHuiSceneBlitDimensionsMatch(2388, 1668, 2388, 1666)) { return 3; }
        SceneRangeState square = {0, 1668, 1668};
        if (!sceneBlitMatches(square)) { return 4; }
        if (CangHuiSceneStaticPrefixEnd(5, 999) != 5) { return 5; }
        if (CangHuiSceneStaticPrefixEnd(5, 0) != 0) { return 6; }
        if (!CangHuiSceneSurfacePixelsAdmissible(2388, 1668, 16777216)) { return 7; }
        if (CangHuiSceneSurfacePixelsAdmissible(0, 1668, 16777216)) { return 8; }
        if (!CangHuiSceneSurfacePixelsAdmissible(4095, 4096, 16777216)) { return 9; }
        if (CangHuiSceneSurfacePixelsAdmissible(4097, 4096, 16777216)) { return 10; }
        if (CangHuiSceneRetainedStaticLayerEnabled(NULL)) { return 11; }
        if (CangHuiSceneRetainedStaticLayerEnabled("0")) { return 12; }
        if (CangHuiSceneRetainedStaticLayerEnabled("true")) { return 13; }
        if (!CangHuiSceneRetainedStaticLayerEnabled("1")) { return 14; }
        NSLog(@"CANGHUI_SCENE_RANGE_TEST passed range=%lu,%lu", (unsigned long)dynamic.location,
            (unsigned long)dynamic.length);
    }
    return 0;
}
