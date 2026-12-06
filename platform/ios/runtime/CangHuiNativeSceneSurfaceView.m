#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>

#include <math.h>
#include <stdint.h>

#import "CangHuiNativeSceneSurfaceView.h"
#import "CangHuiNativeSceneRange.h"
#import "CangHuiRuntimeBootstrap.h"

static const int64_t CangHuiNativeSceneTaskTimeoutNanos = 5000000000LL;
static const NSUInteger CangHuiNativeSceneMaxSurfacePixels = 16 * 1024 * 1024;
static const NSUInteger CangHuiNativeSceneSourceTextureCount = 2;
static const char *CangHuiNativeSceneRetainedStaticEnvironment =
    "CANGHUI_IOS_RETAINED_STATIC_LAYER";

typedef struct CangHuiNativeSceneRenderArguments {
    CangHuiNativeSceneRenderFunction renderFunction;
    int64_t widthMilli;
    int64_t heightMilli;
    int64_t eventKind;
    int64_t xMilli;
    int64_t yMilli;
    uint8_t *output;
    int64_t outputCapacity;
    int64_t outputLength;
    int32_t status;
} CangHuiNativeSceneRenderArguments;

static void *CangHuiNativeSceneRenderTask(void *rawArguments) {
    CangHuiNativeSceneRenderArguments *arguments = rawArguments;
    arguments->status = arguments->renderFunction(
        arguments->widthMilli,
        arguments->heightMilli,
        arguments->eventKind,
        arguments->xMilli,
        arguments->yMilli,
        arguments->output,
        arguments->outputCapacity,
        &arguments->outputLength);
    return rawArguments;
}

static CGFloat CangHuiSceneNumber(NSDictionary *data, NSString *key, CGFloat fallback) {
    NSNumber *value = data[key];
    return [value isKindOfClass:NSNumber.class] ? value.doubleValue : fallback;
}

static NSString *CangHuiSceneString(NSDictionary *data, NSString *key) {
    NSString *value = data[key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static CGFloat CangHuiSceneChannel(NSNumber *value) {
    if (![value isKindOfClass:NSNumber.class]) {
        return 0.0;
    }
    CGFloat channel = value.doubleValue;
    return channel > 1.0 ? channel / 255.0 : channel;
}

static UIColor *CangHuiSceneColor(NSDictionary *color) {
    if (![color isKindOfClass:NSDictionary.class]) {
        return UIColor.clearColor;
    }
    return [UIColor colorWithRed:CangHuiSceneChannel(color[@"r"])
        green:CangHuiSceneChannel(color[@"g"])
        blue:CangHuiSceneChannel(color[@"b"])
        alpha:CangHuiSceneChannel(color[@"a"])];
}

static void CangHuiSceneSetFillColor(CGContextRef context, NSDictionary *color) {
    CGContextSetFillColorWithColor(context, CangHuiSceneColor(color).CGColor);
}

static void CangHuiSceneSetStrokeColor(
    CGContextRef context,
    NSDictionary *color,
    CGFloat width
) {
    CGContextSetStrokeColorWithColor(context, CangHuiSceneColor(color).CGColor);
    CGContextSetLineWidth(context, MAX(0.5, width));
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
}

static CGRect CangHuiSceneRect(NSDictionary *data) {
    return CGRectMake(
        CangHuiSceneNumber(data, @"x", 0.0),
        CangHuiSceneNumber(data, @"y", 0.0),
        CangHuiSceneNumber(data, @"width", 0.0),
        CangHuiSceneNumber(data, @"height", 0.0));
}

static NSMutableDictionary<NSString *, NSDictionary *> *CangHuiSceneDeclaredFonts(void) {
    static NSMutableDictionary<NSString *, NSDictionary *> *fonts = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ fonts = [NSMutableDictionary dictionary]; });
    return fonts;
}

/**
 * Registers one declared face for this process and remembers the name that resolves it.
 *
 * The scene declares a logical family together with the file that provides it; the
 * presenter owns making that family resolvable, so an application never registers an
 * iOS font itself.
 */
static void CangHuiSceneRegisterDeclaredFont(NSString *family, NSString *path) {
    if (family.length == 0 || path.length == 0) { return; }
    NSMutableDictionary<NSString *, NSDictionary *> *fonts = CangHuiSceneDeclaredFonts();
    @synchronized (fonts) {
        if (fonts[family] != nil) { return; }
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) { return; }
    NSURL *url = [NSURL fileURLWithPath:path];
    CFErrorRef error = NULL;
    if (!CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &error)) {
        // Every frame repeats the declaration, so an already-registered face is the
        // expected outcome rather than a failure.
        BOOL alreadyRegistered = error != NULL &&
            CFErrorGetCode(error) == kCTFontManagerErrorAlreadyRegistered;
        if (error != NULL) { CFRelease(error); }
        if (!alreadyRegistered) { return; }
    }
    // A variable font enumerates one descriptor per named instance, and the first one is
    // rarely the default face. Resolve the file's own default instance instead of guessing
    // from the enumeration order.
    NSString *resolved = family;
    CTFontDescriptorRef urlDescriptor = CTFontDescriptorCreateWithAttributes(
        (__bridge CFDictionaryRef)@{ (__bridge NSString *)kCTFontURLAttribute: url });
    CTFontRef probe = urlDescriptor == NULL ? NULL :
        CTFontCreateWithFontDescriptor(urlDescriptor, 12.0, NULL);
    if (probe != NULL) {
        NSString *name = CFBridgingRelease(CTFontCopyPostScriptName(probe));
        if (name.length > 0) { resolved = name; }
        CFRelease(probe);
    }
    if (urlDescriptor != NULL) { CFRelease(urlDescriptor); }
    @synchronized (fonts) { fonts[family] = @{ @"path": path, @"name": resolved }; }
}

static void CangHuiSceneAdoptDeclaredFonts(id value) {
    if (![value isKindOfClass:NSArray.class]) { return; }
    for (id item in (NSArray *)value) {
        if (![item isKindOfClass:NSDictionary.class]) { continue; }
        CangHuiSceneRegisterDeclaredFont(CangHuiSceneString((NSDictionary *)item, @"family"),
            CangHuiSceneString((NSDictionary *)item, @"path"));
    }
}

static NSString *CangHuiSceneResolvedFontName(NSString *family) {
    if (family.length == 0) { return nil; }
    NSMutableDictionary<NSString *, NSDictionary *> *fonts = CangHuiSceneDeclaredFonts();
    NSDictionary *entry = nil;
    @synchronized (fonts) { entry = fonts[family]; }
    NSString *name = entry[@"name"];
    return name.length > 0 ? name : family;
}

/** Creates the declared face used to measure one glyph. */
static CTFontRef CangHuiSceneCreateGlyphFont(NSString *family, CGFloat pointSize) {
    if (family.length == 0) { return NULL; }
    NSMutableDictionary<NSString *, NSDictionary *> *fonts = CangHuiSceneDeclaredFonts();
    NSDictionary *entry = nil;
    @synchronized (fonts) { entry = fonts[family]; }
    NSString *path = entry[@"path"];
    CTFontRef base = NULL;
    if (path.length > 0) {
        // Load the declared file's default instance rather than a named-instance name.
        CTFontDescriptorRef urlDescriptor = CTFontDescriptorCreateWithAttributes(
            (__bridge CFDictionaryRef)@{ (__bridge NSString *)kCTFontURLAttribute:
                [NSURL fileURLWithPath:path] });
        if (urlDescriptor != NULL) {
            base = CTFontCreateWithFontDescriptor(urlDescriptor, pointSize, NULL);
            CFRelease(urlDescriptor);
        }
    }
    if (base == NULL) {
        NSString *name = CangHuiSceneResolvedFontName(family);
        if (name.length == 0) { return NULL; }
        base = CTFontCreateWithName((__bridge CFStringRef)name, pointSize, NULL);
    }
    return base;
}

/**
 * Draws one declared font glyph centred on its rectangle.
 *
 * The glyph is placed from its own ink bounds, not from its advance: an icon font gives
 * every glyph a different box, which is why one fixed offset never centres a set of them.
 * A code point the face does not map stays an explicit no-draw. The declared weight is not
 * applied — the face's default instance is measured and drawn, so metrics and pixels stay
 * one truth.
 */
static BOOL CangHuiSceneDrawFontGlyph(CGContextRef context, NSDictionary *data) {
    NSString *family = CangHuiSceneString(data, @"fontFamily");
    CGFloat codePoint = CangHuiSceneNumber(data, @"fontCodePoint", 0.0);
    if (family.length == 0 || codePoint <= 0.0 || codePoint > 0x10FFFF) { return NO; }
    CGRect target = CangHuiSceneRect(data);
    CGFloat pointSize = CangHuiSceneNumber(data, @"pointSize",
        target.size.height > 0.0 ? target.size.height : 24.0);
    CTFontRef font = CangHuiSceneCreateGlyphFont(family, pointSize);
    if (font == NULL) { return NO; }
    // HM Symbol lives above U+FFFF, so the code point is encoded as UTF-16 instead of
    // being narrowed to a single unichar.
    uint32_t value = (uint32_t)codePoint;
    UniChar characters[2];
    CFIndex length = 1;
    if (value > 0xFFFF) {
        uint32_t offset = value - 0x10000;
        characters[0] = (UniChar)(0xD800 + (offset >> 10));
        characters[1] = (UniChar)(0xDC00 + (offset & 0x3FF));
        length = 2;
    } else {
        characters[0] = (UniChar)value;
    }
    CGGlyph glyphs[2] = { 0, 0 };
    if (!CTFontGetGlyphsForCharacters(font, characters, glyphs, length) || glyphs[0] == 0) {
        CFRelease(font);
        return NO;
    }
    CGRect ink = CTFontGetBoundingRectsForGlyphs(
        font, kCTFontOrientationHorizontal, glyphs, NULL, 1);
    CGFloat baselineX = CGRectGetMidX(target) - (ink.origin.x + ink.size.width / 2.0);
    CGFloat baselineY = CGRectGetMidY(target) + (ink.origin.y + ink.size.height / 2.0);
    NSString *faceName = CFBridgingRelease(CTFontCopyPostScriptName(font));
    CFRelease(font);
    UIFont *uiFont = faceName.length > 0 ? [UIFont fontWithName:faceName size:pointSize] : nil;
    if (uiFont == nil) { return NO; }
    NSString *glyphText = [NSString stringWithCharacters:characters length:(NSUInteger)length];
    NSDictionary *attributes = @{
        NSFontAttributeName: uiFont,
        NSForegroundColorAttributeName: CangHuiSceneColor(data[@"color"]),
    };
    CGContextSaveGState(context);
    UIGraphicsPushContext(context);
    // `drawAtPoint:` takes the top-left of the line box, so the measured baseline is
    // converted through the face's own ascender.
    [glyphText drawAtPoint:CGPointMake(baselineX, baselineY - uiFont.ascender)
        withAttributes:attributes];
    UIGraphicsPopContext();
    CGContextRestoreGState(context);
    return YES;
}

static CGPathRef CangHuiSceneCreateRoundedRectPath(CGRect rect, CGFloat radius) {
    CGFloat bounded = MIN(MAX(0.0, radius), MIN(CGRectGetWidth(rect), CGRectGetHeight(rect)) / 2.0);
    return CGPathCreateWithRoundedRect(rect, bounded, bounded, NULL);
}

static void CangHuiSceneFillRoundedRect(CGContextRef context, CGRect rect, CGFloat radius) {
    CGPathRef path = CangHuiSceneCreateRoundedRectPath(rect, radius);
    CGContextAddPath(context, path);
    CGContextFillPath(context);
    CGPathRelease(path);
}

static void CangHuiSceneStrokeRoundedRect(CGContextRef context, CGRect rect, CGFloat radius) {
    CGPathRef path = CangHuiSceneCreateRoundedRectPath(rect, radius);
    CGContextAddPath(context, path);
    CGContextStrokePath(context);
    CGPathRelease(path);
}

static void CangHuiSceneDrawText(CGContextRef context, NSDictionary *data) {
    NSString *value = data[@"text"];
    if (![value isKindOfClass:NSString.class] || value.length == 0) {
        return;
    }
    CGFloat pointSize = CangHuiSceneNumber(data, @"pointSize", 14.0);
    // A declared family has to reach the host's own font stack, otherwise a registered
    // face silently falls back to the system font on the device.
    NSString *requestedFamily = CangHuiSceneString(data, @"font");
    if (requestedFamily.length == 0) {
        requestedFamily = CangHuiSceneString(data, @"resolvedFamily");
    }
    UIFont *font = nil;
    if (requestedFamily.length > 0) {
        font = [UIFont fontWithName:CangHuiSceneResolvedFontName(requestedFamily) size:pointSize];
    }
    if (font == nil) {
        font = [data[@"bold"] boolValue]
            ? [UIFont boldSystemFontOfSize:pointSize]
            : [UIFont systemFontOfSize:pointSize];
    }
    NSMutableParagraphStyle *paragraph = [NSMutableParagraphStyle new];
    NSString *alignment = data[@"alignment"];
    paragraph.alignment = [alignment isEqualToString:@"center"]
        ? NSTextAlignmentCenter
        : [alignment isEqualToString:@"right"]
            ? NSTextAlignmentRight
            : NSTextAlignmentLeft;
    paragraph.lineBreakMode = NSLineBreakByWordWrapping;
    NSDictionary *attributes = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: CangHuiSceneColor(data[@"color"]),
        NSParagraphStyleAttributeName: paragraph,
    };
    CGFloat x = CangHuiSceneNumber(data, @"x", 0.0);
    CGFloat y = CangHuiSceneNumber(data, @"y", 0.0);
    CGFloat width = CangHuiSceneNumber(data, @"width", 0.0);
    CGFloat height = CangHuiSceneNumber(data, @"height", 0.0);
    // A centered string arrives with the anchor and the measurement the recorder used.
    // If we keep the recorded top-left we re-derive geometry from a different font stack,
    // which is exactly how one icon ends up off-centre by a different amount per platform.
    // Centre on our own ink box instead, and keep the recorded values as the honest fallback.
    BOOL centered = [CangHuiSceneString(data, @"anchor") isEqualToString:@"center"];
    CGSize inkSize = CGSizeZero;
    if (centered) {
        NSAttributedString *measured = [[NSAttributedString alloc] initWithString:value
            attributes:attributes];
        CGRect ink = [measured boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
            context:nil];
        inkSize = ink.size;
        x = CangHuiSceneNumber(data, @"anchorX", x) - inkSize.width / 2.0;
        y = CangHuiSceneNumber(data, @"anchorY", y) - inkSize.height / 2.0;
    }
    CGContextSaveGState(context);
    UIGraphicsPushContext(context);
    if (width > 0.0 && height > 0.0) {
        [value drawWithRect:CGRectMake(x, y, width, height)
            options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
            attributes:attributes context:nil];
    } else {
        [value drawAtPoint:CGPointMake(x, y) withAttributes:attributes];
    }
    UIGraphicsPopContext();
    CGContextRestoreGState(context);
}

static void CangHuiSceneDrawSymbol(CGContextRef context, NSDictionary *data) {
    NSString *provider = data[@"provider"];
    NSString *name = data[@"name"];
    // A font-based Symbol carries its own family and code point. The application must not
    // have to register the face or map semantic names to private code points, so resolve
    // the declared family here and draw the glyph natively. Unknown families fall through
    // to an explicit no-draw instead of a blank success.
    NSString *symbolKind = CangHuiSceneString(data, @"symbolKind");
    NSString *fontFamily = CangHuiSceneString(data, @"fontFamily");
    CGFloat fontCodePoint = CangHuiSceneNumber(data, @"fontCodePoint", 0.0);
    if ([symbolKind isEqualToString:@"font-glyph"] && fontFamily.length > 0 && fontCodePoint > 0.0) {
        // A font glyph never falls through to a system image: an unresolvable family or an
        // unmapped code point stays an explicit no-draw instead of a blank success.
        CangHuiSceneDrawFontGlyph(context, data);
        return;
    }
    if (![provider isEqualToString:@"sf"] ||
        ![name isKindOfClass:NSString.class] || name.length == 0) {
        return;
    }
    UIImage *image = [[UIImage systemImageNamed:name]
        imageWithTintColor:CangHuiSceneColor(data[@"color"])
        renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (image == nil) {
        return;
    }
    CGContextSaveGState(context);
    UIGraphicsPushContext(context);
    [image drawInRect:CangHuiSceneRect(data)];
    UIGraphicsPopContext();
    CGContextRestoreGState(context);
}

static void CangHuiSceneDrawCommand(
    CGContextRef context,
    NSDictionary *command,
    NSInteger *clipDepth
) {
    NSString *kind = command[@"kind"];
    NSDictionary *data = command[@"data"];
    if (![kind isKindOfClass:NSString.class] || ![data isKindOfClass:NSDictionary.class]) {
        return;
    }
    if ([kind isEqualToString:@"scene.begin"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGContextFillRect(context, CGRectMake(0.0, 0.0,
            CangHuiSceneNumber(data, @"width", 0.0),
            CangHuiSceneNumber(data, @"height", 0.0)));
    } else if ([kind isEqualToString:@"paint.clear"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGContextFillRect(context, CGContextGetClipBoundingBox(context));
    } else if ([kind isEqualToString:@"clip.push"]) {
        CGContextSaveGState(context);
        CGContextClipToRect(context, CangHuiSceneRect(data));
        *clipDepth += 1;
    } else if ([kind isEqualToString:@"clip.pop"]) {
        if (*clipDepth > 0) {
            CGContextRestoreGState(context);
            *clipDepth -= 1;
        }
    } else if ([kind isEqualToString:@"paint.fill"] ||
        [kind isEqualToString:@"paint.rect"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGRect rect = CangHuiSceneRect(data);
        if ([kind isEqualToString:@"paint.rect"]) {
            CangHuiSceneSetStrokeColor(context, data[@"color"], 1.0);
            CGContextStrokeRect(context, rect);
        } else {
            CGContextFillRect(context, rect);
        }
    } else if ([kind isEqualToString:@"paint.fill-rounded-rect"] ||
        [kind isEqualToString:@"paint.fill-rounded-soft"] ||
        [kind isEqualToString:@"paint.fill-rounded-gradient"] ||
        [kind isEqualToString:@"paint.fill-per-corner-rounded-rect"]) {
        NSDictionary *color = data[@"color"] ?: data[@"start"];
        CangHuiSceneSetFillColor(context, color);
        CangHuiSceneFillRoundedRect(context, CangHuiSceneRect(data),
            CangHuiSceneNumber(data, @"radius", 8.0));
    } else if ([kind isEqualToString:@"paint.stroke-rounded-rect"] ||
        [kind isEqualToString:@"paint.stroke-rounded-rect-dashed"]) {
        CangHuiSceneSetStrokeColor(context, data[@"color"],
            CangHuiSceneNumber(data, @"strokeWidth",
                CangHuiSceneNumber(data, @"width", 1.0)));
        CangHuiSceneStrokeRoundedRect(context, CangHuiSceneRect(data),
            CangHuiSceneNumber(data, @"radius", 8.0));
    } else if ([kind isEqualToString:@"paint.line"] ||
        [kind isEqualToString:@"paint.stroke-line"]) {
        CangHuiSceneSetStrokeColor(context, data[@"color"],
            CangHuiSceneNumber(data, @"width", 1.0));
        CGContextMoveToPoint(context,
            CangHuiSceneNumber(data, @"x1", 0.0), CangHuiSceneNumber(data, @"y1", 0.0));
        CGContextAddLineToPoint(context,
            CangHuiSceneNumber(data, @"x2", 0.0), CangHuiSceneNumber(data, @"y2", 0.0));
        CGContextStrokePath(context);
    } else if ([kind isEqualToString:@"paint.fill-circle"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGFloat radius = CangHuiSceneNumber(data, @"radius", 0.0);
        CGContextFillEllipseInRect(context, CGRectMake(
            CangHuiSceneNumber(data, @"cx", 0.0) - radius,
            CangHuiSceneNumber(data, @"cy", 0.0) - radius,
            radius * 2.0, radius * 2.0));
    } else if ([kind isEqualToString:@"paint.circle"] ||
        [kind isEqualToString:@"paint.stroke-circle"]) {
        CangHuiSceneSetStrokeColor(context, data[@"color"],
            CangHuiSceneNumber(data, @"width", 1.0));
        CGFloat radius = CangHuiSceneNumber(data, @"radius", 0.0);
        CGContextStrokeEllipseInRect(context, CGRectMake(
            CangHuiSceneNumber(data, @"cx", 0.0) - radius,
            CangHuiSceneNumber(data, @"cy", 0.0) - radius,
            radius * 2.0, radius * 2.0));
    } else if ([kind isEqualToString:@"paint.point"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGFloat x = CangHuiSceneNumber(data, @"x", 0.0);
        CGFloat y = CangHuiSceneNumber(data, @"y", 0.0);
        CGContextFillEllipseInRect(context, CGRectMake(x - 2.0, y - 2.0, 4.0, 4.0));
    } else if ([kind isEqualToString:@"paint.ripple"]) {
        CangHuiSceneSetFillColor(context, data[@"color"]);
        CGFloat radius = CangHuiSceneNumber(data, @"rippleRadius", 0.0);
        CGContextFillEllipseInRect(context, CGRectMake(
            CangHuiSceneNumber(data, @"cx", 0.0) - radius,
            CangHuiSceneNumber(data, @"cy", 0.0) - radius,
            radius * 2.0, radius * 2.0));
    } else if ([kind isEqualToString:@"text"]) {
        CangHuiSceneDrawText(context, data);
    } else if ([kind isEqualToString:@"symbol"]) {
        CangHuiSceneDrawSymbol(context, data);
    } else if ([kind isEqualToString:@"transform.scale"]) {
        CGContextScaleCTM(context,
            CangHuiSceneNumber(data, @"x", 1.0), CangHuiSceneNumber(data, @"y", 1.0));
    }
}

typedef struct CangHuiSceneContextState {
    CGContextRef context;
    NSInteger clipDepth;
} CangHuiSceneContextState;

static void CangHuiSceneCloseContextState(CangHuiSceneContextState *state) {
    if (state->context == NULL) {
        return;
    }
    while (state->clipDepth > 0) {
        CGContextRestoreGState(state->context);
        state->clipDepth -= 1;
    }
}

static void CangHuiSceneDrawCommands(
    CangHuiSceneContextState *state,
    NSArray<NSDictionary *> *commands,
    NSUInteger start,
    NSUInteger end
) {
    for (NSUInteger index = start; index < end; index += 1) {
        NSDictionary *command = commands[index];
        if ([command isKindOfClass:NSDictionary.class]) {
            CangHuiSceneDrawCommand(state->context, command, &state->clipDepth);
        }
    }
}

static BOOL CangHuiSceneBlitMatches(
    id<MTLTexture> source,
    id<MTLTexture> destination
) {
    return CangHuiSceneBlitDimensionsMatch(
        source.width, source.height, destination.width, destination.height);
}

@interface CangHuiNativeSceneSurfaceView ()
@property(nonatomic, assign) CangHuiNativeSceneRenderFunction canghuiRenderFunction;
@property(nonatomic, assign) BOOL canghuiSceneDirty;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *canghuiPendingSceneEvents;
@property(nonatomic, strong, nullable) NSData *canghuiPendingSceneReport;
@property(nonatomic, readwrite) NSInteger canghuiPresentedSceneFrameCount;
@property(nonatomic, readwrite) int64_t canghuiLatestInputCount;
@property(nonatomic, copy, readwrite) NSString *canghuiLatestSelectedAction;
@property(nonatomic, copy, readwrite, nullable) NSData *canghuiLatestSceneReport;
@property(nonatomic, assign) NSUInteger canghuiStaticCachePixelWidth;
@property(nonatomic, assign) NSUInteger canghuiStaticCachePixelHeight;
@property(nonatomic, assign) CGFloat canghuiStaticCacheScale;
@property(nonatomic, copy, nullable) NSString *canghuiStaticCacheKey;
@property(nonatomic, strong, nullable) NSData *canghuiStaticLayerPixels;
@property(nonatomic, assign) BOOL canghuiStaticPixelsCurrent;
@property(nonatomic, strong, nullable) NSMutableData *canghuiReusableRasterPixels;
@property(nonatomic, assign) CGContextRef canghuiReusableRasterContext;
@property(nonatomic, assign) NSUInteger canghuiRasterPixelWidth;
@property(nonatomic, assign) NSUInteger canghuiRasterPixelHeight;
@property(nonatomic, assign) CGFloat canghuiRasterScale;
@property(nonatomic, strong) NSMutableArray *canghuiSourceTextures;
@property(nonatomic, strong) NSMutableIndexSet *canghuiSourceTexturesInFlight;
@property(nonatomic, assign) NSUInteger canghuiNextSourceTextureIndex;
@property(nonatomic, assign) NSUInteger canghuiSourceTextureEpoch;
@end

@implementation CangHuiNativeSceneSurfaceView

- (instancetype)initWithFrame:(CGRect)frame
    renderFunction:(CangHuiNativeSceneRenderFunction)renderFunction {
    NSParameterAssert(renderFunction != NULL);
    self = [super initWithFrame:frame];
    if (self != nil) {
        _canghuiRenderFunction = renderFunction;
        _canghuiSceneDirty = YES;
        _canghuiPendingSceneEvents = [NSMutableArray array];
        _canghuiLatestSelectedAction = @"";
        _canghuiSourceTextures = [NSMutableArray arrayWithCapacity:CangHuiNativeSceneSourceTextureCount];
        _canghuiSourceTexturesInFlight = [NSMutableIndexSet indexSet];
        self.canghuiMetalLayer.framebufferOnly = NO;
    }
    return self;
}

- (void)dealloc {
    if (_canghuiReusableRasterContext != NULL) {
        CGContextRelease(_canghuiReusableRasterContext);
        _canghuiReusableRasterContext = NULL;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self canghuiMarkNativeSceneDirty];
}

- (void)canghuiMarkNativeSceneDirty {
    self.canghuiSceneDirty = YES;
}

- (void)canghuiEnqueueNativeSceneEvent:(CangHuiNativeSceneEventKind)eventKind
    atPoint:(CGPoint)point {
    [self.canghuiPendingSceneEvents addObject:@{
        @"kind": @(eventKind),
        @"x": @(point.x),
        @"y": @(point.y),
    }];
    [self canghuiMarkNativeSceneDirty];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (touch != nil) {
        [self canghuiEnqueueNativeSceneEvent:CangHuiNativeSceneEventPress
            atPoint:[touch locationInView:self]];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (touch != nil) {
        [self canghuiEnqueueNativeSceneEvent:CangHuiNativeSceneEventMove
            atPoint:[touch locationInView:self]];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (touch != nil) {
        [self canghuiEnqueueNativeSceneEvent:CangHuiNativeSceneEventRelease
            atPoint:[touch locationInView:self]];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    CGPoint point = touch == nil ? CGPointZero : [touch locationInView:self];
    [self canghuiEnqueueNativeSceneEvent:CangHuiNativeSceneEventCancel atPoint:point];
}

- (NSData *)canghuiReportForEventKind:(CangHuiNativeSceneEventKind)eventKind
    point:(CGPoint)point
    eventCommitted:(BOOL *)eventCommitted {
    if (eventCommitted != NULL) {
        *eventCommitted = NO;
    }
    if (self.canghuiRenderFunction == NULL ||
        self.bounds.size.width <= 0.0 || self.bounds.size.height <= 0.0) {
        return nil;
    }
    CangHuiNativeSceneRenderArguments arguments = {
        .renderFunction = self.canghuiRenderFunction,
        .widthMilli = llround(self.bounds.size.width * 1000.0),
        .heightMilli = llround(self.bounds.size.height * 1000.0),
        .eventKind = eventKind,
        .xMilli = llround(point.x * 1000.0),
        .yMilli = llround(point.y * 1000.0),
        .output = NULL,
        .outputCapacity = 0,
        .outputLength = 0,
        .status = -1,
    };
    CangHuiRuntimeTaskResult sizeResult = canghui_runtime_run_task(
        CangHuiNativeSceneRenderTask, &arguments, CangHuiNativeSceneTaskTimeoutNanos);
    if (sizeResult.status != 0 || arguments.status != -2 || arguments.outputLength <= 0) {
        return nil;
    }
    if (eventCommitted != NULL && eventKind != CangHuiNativeSceneEventNone) {
        *eventCommitted = YES;
    }
    NSMutableData *buffer = [NSMutableData dataWithLength:(NSUInteger)arguments.outputLength];
    arguments.output = buffer.mutableBytes;
    arguments.outputCapacity = arguments.outputLength;
    arguments.outputLength = 0;
    arguments.status = -1;
    // The sizing callback commits the input once; the copy callback snapshots the resulting scene.
    arguments.eventKind = CangHuiNativeSceneEventNone;
    CangHuiRuntimeTaskResult renderResult = canghui_runtime_run_task(
        CangHuiNativeSceneRenderTask, &arguments, CangHuiNativeSceneTaskTimeoutNanos);
    if (renderResult.status != 0 || arguments.status != 0 || arguments.outputLength <= 0 ||
        arguments.outputLength > (int64_t)buffer.length) {
        return nil;
    }
    return [NSData dataWithBytes:buffer.bytes length:(NSUInteger)arguments.outputLength];
}

- (void)canghuiReplayNativeSceneTapAtPoint:(CGPoint)point {
    NSData *report = [self canghuiReportForEventKind:CangHuiNativeSceneEventActivate
        point:point eventCommitted:NULL];
    if (report != nil) {
        self.canghuiPendingSceneReport = report;
    }
    [self canghuiMarkNativeSceneDirty];
}

- (BOOL)canghuiDecodeSceneReport:(NSData *)reportData
    intoContext:(CGContextRef)context
    staticContext:(nullable CGContextRef)staticContext
    destinationHasStaticPixels:(BOOL)destinationHasStaticPixels
    commandCount:(NSUInteger *)commandCount {
    NSError *error = nil;
    NSDictionary *report = [NSJSONSerialization JSONObjectWithData:reportData options:0 error:&error];
    NSArray *frames = [report isKindOfClass:NSDictionary.class] ? report[@"frames"] : nil;
    NSDictionary *frame = [frames isKindOfClass:NSArray.class] ? frames.lastObject : nil;
    NSArray *commands = [frame isKindOfClass:NSDictionary.class] ? frame[@"drawIr"] : nil;
    if (error != nil || ![commands isKindOfClass:NSArray.class] || commands.count == 0) {
        return NO;
    }
    CangHuiSceneAdoptDeclaredFonts(frame[@"fonts"]);
    NSDictionary *receipt = [frame[@"retainedScene"] isKindOfClass:NSDictionary.class]
        ? frame[@"retainedScene"] : nil;
    NSNumber *staticCountValue = [receipt[@"staticCommandCount"] isKindOfClass:NSNumber.class]
        ? receipt[@"staticCommandCount"] : nil;
    NSUInteger staticCount = staticCountValue == nil ? 0 :
        MIN((NSUInteger)MAX(0LL, staticCountValue.longLongValue), commands.count);
    NSString *cacheKey = [receipt[@"key"] isKindOfClass:NSString.class] ? receipt[@"key"] : nil;
    BOOL retainedScene = cacheKey != nil && staticCount > 0 &&
        CangHuiSceneRetainedStaticLayerEnabled(
            getenv(CangHuiNativeSceneRetainedStaticEnvironment));
    BOOL buildStaticLayer = retainedScene && staticContext != NULL;
    BOOL skipStaticPrefix = retainedScene && destinationHasStaticPixels;
    NSUInteger staticPrefixEnd = CangHuiSceneStaticPrefixEnd(
        commands.count, (long long)staticCount);
    CangHuiSceneContextState destination = { context, 0 };
    if (!retainedScene) {
        CangHuiSceneDrawCommands(&destination, commands, 0, commands.count);
        CangHuiSceneCloseContextState(&destination);
    } else {
        if (buildStaticLayer) {
            // Static and dynamic ranges may carry independent clip stacks. The
            // static range is recorded into its own bitmap and then replayed once
            // into the complete output frame. Any clip left open belongs to that
            // pass only and must never alter the dynamic range.
            CangHuiSceneContextState staticState = { staticContext, 0 };
            CangHuiSceneDrawCommands(&staticState, commands, 0, staticPrefixEnd);
            CangHuiSceneCloseContextState(&staticState);
        }
        if (!skipStaticPrefix) {
            CangHuiSceneDrawCommands(&destination, commands, 0, staticPrefixEnd);
        }
        CangHuiSceneDrawCommands(
            &destination, commands, staticPrefixEnd, commands.count);
        CangHuiSceneCloseContextState(&destination);
    }
    self.canghuiLatestInputCount = [frame[@"inputCount"] longLongValue];
    NSString *selectedAction = frame[@"selectedAction"];
    self.canghuiLatestSelectedAction = [selectedAction isKindOfClass:NSString.class]
        ? selectedAction : @"";
    self.canghuiLatestSceneReport = reportData;
    if (commandCount != NULL) {
        *commandCount = commands.count;
    }
    self.canghuiStaticPixelsCurrent = retainedScene && !skipStaticPrefix &&
        (buildStaticLayer || destinationHasStaticPixels) &&
        self.canghuiStaticLayerPixels != nil && self.canghuiStaticCacheKey != nil;
    return YES;
}

- (nullable NSMutableData *)canghuiPrepareReusableRasterAtWidth:(NSUInteger)pixelWidth
    height:(NSUInteger)pixelHeight
    scale:(CGFloat)scale {
    if (!CangHuiSceneSurfacePixelsAdmissible(
            pixelWidth, pixelHeight, CangHuiNativeSceneMaxSurfacePixels)) {
        return nil;
    }
    if (self.canghuiReusableRasterPixels != nil &&
        self.canghuiReusableRasterContext != NULL &&
        self.canghuiRasterPixelWidth == pixelWidth &&
        self.canghuiRasterPixelHeight == pixelHeight &&
        fabs(self.canghuiRasterScale - scale) < 0.0001) {
        return self.canghuiReusableRasterPixels;
    }

    if (self.canghuiReusableRasterContext != NULL) {
        CGContextRelease(self.canghuiReusableRasterContext);
        self.canghuiReusableRasterContext = NULL;
    }
    self.canghuiReusableRasterPixels = nil;
    NSUInteger bytesPerRow = pixelWidth * 4;
    NSMutableData *pixels = [NSMutableData dataWithLength:bytesPerRow * pixelHeight];
    if (pixels == nil || pixels.length != bytesPerRow * pixelHeight) {
        return nil;
    }
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels.mutableBytes, pixelWidth, pixelHeight, 8, bytesPerRow, colorSpace,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) {
        return nil;
    }
    CGContextScaleCTM(context, scale, scale);
    CGContextTranslateCTM(context, 0.0, self.bounds.size.height);
    CGContextScaleCTM(context, 1.0, -1.0);
    self.canghuiReusableRasterPixels = pixels;
    self.canghuiReusableRasterContext = context;
    self.canghuiRasterPixelWidth = pixelWidth;
    self.canghuiRasterPixelHeight = pixelHeight;
    self.canghuiRasterScale = scale;
    return pixels;
}

- (nullable id<MTLTexture>)canghuiAcquireSourceTextureAtWidth:(NSUInteger)pixelWidth
    height:(NSUInteger)pixelHeight {
    if (self.canghuiSourceTextures.count != CangHuiNativeSceneSourceTextureCount) {
        self.canghuiSourceTextures = [NSMutableArray arrayWithCapacity:
            CangHuiNativeSceneSourceTextureCount];
        for (NSUInteger index = 0; index < CangHuiNativeSceneSourceTextureCount; index += 1) {
            [self.canghuiSourceTextures addObject:NSNull.null];
        }
        [self.canghuiSourceTexturesInFlight removeAllIndexes];
        self.canghuiNextSourceTextureIndex = 0;
        self.canghuiSourceTextureEpoch += 1;
    }

    for (NSUInteger offset = 0; offset < CangHuiNativeSceneSourceTextureCount; offset += 1) {
        NSUInteger index = (self.canghuiNextSourceTextureIndex + offset) %
            CangHuiNativeSceneSourceTextureCount;
        if ([self.canghuiSourceTexturesInFlight containsIndex:index]) {
            continue;
        }
        id slot = self.canghuiSourceTextures[index];
        id<MTLTexture> texture = [slot conformsToProtocol:@protocol(MTLTexture)] ? slot : nil;
        if (texture == nil || texture.width != pixelWidth || texture.height != pixelHeight) {
            MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                width:pixelWidth height:pixelHeight mipmapped:NO];
            descriptor.storageMode = MTLStorageModeShared;
            descriptor.usage = MTLTextureUsageShaderRead;
            texture = [self.canghuiDevice newTextureWithDescriptor:descriptor];
            if (texture == nil) {
                return nil;
            }
            self.canghuiSourceTextures[index] = texture;
            self.canghuiSourceTextureEpoch += 1;
        }
        [self.canghuiSourceTexturesInFlight addIndex:index];
        self.canghuiNextSourceTextureIndex =
            (index + 1) % CangHuiNativeSceneSourceTextureCount;
        return texture;
    }
    return nil;
}

- (void)canghuiDrawFrame {
    if (!self.canghuiSceneDirty || self.canghuiCommandQueue == nil || self.canghuiDevice == nil) {
        return;
    }
    self.canghuiSceneDirty = NO;
    NSData *reportData = self.canghuiPendingSceneReport;
    self.canghuiPendingSceneReport = nil;
    NSArray<NSDictionary *> *events = [self.canghuiPendingSceneEvents copy];
    [self.canghuiPendingSceneEvents removeAllObjects];
    NSUInteger eventIndex = 0;
    for (NSDictionary *event in events) {
        CGPoint point = CGPointMake([event[@"x"] doubleValue], [event[@"y"] doubleValue]);
        BOOL eventCommitted = NO;
        reportData = [self canghuiReportForEventKind:[event[@"kind"] longLongValue]
            point:point eventCommitted:&eventCommitted];
        if (reportData == nil) {
            NSUInteger pendingIndex = eventCommitted ? eventIndex + 1 : eventIndex;
            if (pendingIndex < events.count) {
                [self.canghuiPendingSceneEvents addObjectsFromArray:[events
                    subarrayWithRange:NSMakeRange(pendingIndex, events.count - pendingIndex)]];
            }
            self.canghuiSceneDirty = YES;
            return;
        }
        eventIndex += 1;
    }
    if (reportData == nil) {
        reportData = [self canghuiReportForEventKind:CangHuiNativeSceneEventNone
            point:CGPointZero eventCommitted:NULL];
    }
    if (reportData == nil) {
        self.canghuiSceneDirty = YES;
        return;
    }

    CAMetalLayer *metalLayer = self.canghuiMetalLayer;
    NSUInteger pixelWidth = (NSUInteger)MAX(1.0, metalLayer.drawableSize.width);
    NSUInteger pixelHeight = (NSUInteger)MAX(1.0, metalLayer.drawableSize.height);
    CGFloat scale = metalLayer.contentsScale > 0.0 ? metalLayer.contentsScale : 1.0;
    NSMutableData *pixels = [self canghuiPrepareReusableRasterAtWidth:pixelWidth
        height:pixelHeight scale:scale];
    if (pixels == nil) {
        self.canghuiSceneDirty = NO;
        return;
    }
    CGContextRef context = self.canghuiReusableRasterContext;
    CGContextSaveGState(context);
    @try {
        NSString *retainedCacheKey = nil;
        NSInteger retainedStaticCount = 0;
        NSError *inspectionError = nil;
        NSDictionary *inspection = [NSJSONSerialization JSONObjectWithData:reportData options:0
            error:&inspectionError];
        NSArray *inspectionFrames = [inspection isKindOfClass:NSDictionary.class] ?
            inspection[@"frames"] : nil;
        NSDictionary *inspectionFrame = [inspectionFrames isKindOfClass:NSArray.class] ?
            inspectionFrames.lastObject : nil;
        NSDictionary *inspectionReceipt = [inspectionFrame[@"retainedScene"]
            isKindOfClass:NSDictionary.class] ? inspectionFrame[@"retainedScene"] : nil;
        if ([inspectionReceipt[@"key"] isKindOfClass:NSString.class]) {
            retainedCacheKey = inspectionReceipt[@"key"];
            retainedStaticCount = [inspectionReceipt[@"staticCommandCount"] integerValue];
        }
        NSString *receiptStatus = [inspectionReceipt[@"status"] isKindOfClass:NSString.class] ?
            inspectionReceipt[@"status"] : @"";
        NSMutableData *staticPixels = nil;
        CGContextRef staticContext = NULL;
        BOOL reusableStatic = CangHuiSceneRetainedStaticLayerEnabled(
                getenv(CangHuiNativeSceneRetainedStaticEnvironment)) &&
            [receiptStatus isEqualToString:@"reused"] &&
            retainedCacheKey != nil &&
            self.canghuiStaticPixelsCurrent &&
            self.canghuiStaticLayerPixels != nil &&
            [self.canghuiStaticCacheKey isEqualToString:retainedCacheKey] &&
            self.canghuiStaticCachePixelWidth == pixelWidth &&
            self.canghuiStaticCachePixelHeight == pixelHeight &&
            self.canghuiStaticCacheScale == scale;
        @try {
            if (retainedCacheKey != nil && !reusableStatic) {
                staticPixels = [NSMutableData dataWithLength:pixelWidth * pixelHeight * 4];
                staticContext = CGBitmapContextCreate(
                    staticPixels.mutableBytes, pixelWidth, pixelHeight, 8, pixelWidth * 4,
                    CGColorSpaceCreateDeviceRGB(),
                    kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
                if (staticContext != NULL) {
                    CGContextScaleCTM(staticContext, scale, scale);
                    CGContextTranslateCTM(staticContext, 0.0, self.bounds.size.height);
                    CGContextScaleCTM(staticContext, 1.0, -1.0);
                }
            }
            if (reusableStatic) {
                memcpy(pixels.mutableBytes, self.canghuiStaticLayerPixels.bytes, pixels.length);
            }
            NSUInteger commandCount = 0;
            BOOL rendered = [self canghuiDecodeSceneReport:reportData intoContext:context
                staticContext:staticContext destinationHasStaticPixels:reusableStatic
                commandCount:&commandCount];
            if (!rendered) {
                self.canghuiSceneDirty = YES;
                return;
            }
            if (retainedCacheKey != nil && staticContext != NULL && retainedStaticCount > 0) {
                self.canghuiStaticLayerPixels = staticPixels;
                self.canghuiStaticCacheKey = retainedCacheKey;
                self.canghuiStaticCachePixelWidth = pixelWidth;
                self.canghuiStaticCachePixelHeight = pixelHeight;
                self.canghuiStaticCacheScale = scale;
            }
            self.canghuiStaticPixelsCurrent =
                ((retainedCacheKey != nil && staticContext != NULL && retainedStaticCount > 0) ||
                 reusableStatic);

            id<MTLTexture> source = [self canghuiAcquireSourceTextureAtWidth:pixelWidth
                height:pixelHeight];
            if (source == nil) {
                self.canghuiSceneDirty = YES;
                return;
            }
            NSUInteger sourceSlot = [self.canghuiSourceTextures indexOfObjectIdenticalTo:source];
            NSUInteger sourceEpoch = self.canghuiSourceTextureEpoch;
            [source replaceRegion:MTLRegionMake2D(0, 0, pixelWidth, pixelHeight)
                mipmapLevel:0 withBytes:pixels.bytes bytesPerRow:pixelWidth * 4];
            id<CAMetalDrawable> drawable = [metalLayer nextDrawable];
            if (drawable == nil) {
                [self.canghuiSourceTexturesInFlight removeIndex:sourceSlot];
                self.canghuiSceneDirty = YES;
                return;
            }
            id<MTLTexture> drawableTexture = drawable.texture;
            if (!CangHuiSceneBlitMatches(source, drawableTexture)) {
                // A resize can replace the drawable between rasterization and acquisition.
                // Rebuild on the next display-link tick instead of presenting a mismatched
                // full-screen blit.
                [self.canghuiSourceTexturesInFlight removeIndex:sourceSlot];
                self.canghuiSceneDirty = YES;
                return;
            }
            id<MTLCommandBuffer> commandBuffer = [self.canghuiCommandQueue commandBuffer];
            if (commandBuffer == nil) {
                [self.canghuiSourceTexturesInFlight removeIndex:sourceSlot];
                self.canghuiSceneDirty = YES;
                return;
            }
            id<MTLBlitCommandEncoder> blit = [commandBuffer blitCommandEncoder];
            if (blit == nil) {
                [self.canghuiSourceTexturesInFlight removeIndex:sourceSlot];
                self.canghuiSceneDirty = YES;
                return;
            }
            [blit copyFromTexture:source sourceSlice:0 sourceLevel:0
                sourceOrigin:MTLOriginMake(0, 0, 0)
                sourceSize:MTLSizeMake(source.width, source.height, 1)
                toTexture:drawableTexture destinationSlice:0 destinationLevel:0
                destinationOrigin:MTLOriginMake(0, 0, 0)];
            [blit endEncoding];
            [commandBuffer presentDrawable:drawable];
            __weak CangHuiNativeSceneSurfaceView *weakSelf = self;
            [commandBuffer addCompletedHandler:^(id<MTLCommandBuffer> completedBuffer) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    CangHuiNativeSceneSurfaceView *survivor = weakSelf;
                    if (survivor == nil || survivor.canghuiSourceTextureEpoch != sourceEpoch) {
                        return;
                    }
                    [survivor.canghuiSourceTexturesInFlight removeIndex:sourceSlot];
                    if (completedBuffer.status == MTLCommandBufferStatusCompleted &&
                        commandCount > 8) {
                        survivor.canghuiPresentedSceneFrameCount += 1;
                    }
                });
            }];
            [commandBuffer commit];
        } @finally {
            if (staticContext != NULL) {
                CGContextRelease(staticContext);
            }
        }
    } @finally {
        // The base scale/flip state is installed once. Per-frame commands run
        // inside this save/restore so transform.scale and clip state cannot leak
        // into the next UI state while the context itself remains reusable.
        CGContextRestoreGState(context);
    }
}

- (BOOL)canghuiHasPresentedNativeScene {
    return self.canghuiPresentedSceneFrameCount > 0;
}

@end
