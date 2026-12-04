#ifndef CANGHUI_NATIVE_SCENE_RANGE_H
#define CANGHUI_NATIVE_SCENE_RANGE_H

#include <stdbool.h>
#include <stddef.h>
#include <string.h>

/*
 * The merged retained command stream is:
 *
 *   scene.begin, static commands..., dynamic commands...
 *
 * `staticCommandCount` excludes scene.begin, so the bounded static prefix ends
 * after one additional command. Malformed counts fail closed.
 */
static inline size_t CangHuiSceneStaticPrefixEnd(
    size_t commandCount,
    long long staticCommandCount
) {
    if (commandCount == 0 || staticCommandCount <= 0) {
        return 0;
    }
    size_t staticCount = (size_t)staticCommandCount;
    if (staticCount >= commandCount) {
        return commandCount;
    }
    return staticCount + 1;
}

static inline bool CangHuiSceneBlitDimensionsMatch(
    size_t sourceWidth,
    size_t sourceHeight,
    size_t destinationWidth,
    size_t destinationHeight
) {
    return sourceWidth > 0 && sourceHeight > 0 &&
        sourceWidth == destinationWidth && sourceHeight == destinationHeight;
}

/*
 * Mirrors the SDL executor's default surface budget. Check division before
 * multiplication so malformed surface dimensions cannot overflow the byte
 * count that will be passed to malloc/NSMutableData.
 */
static inline bool CangHuiSceneSurfacePixelsAdmissible(
    size_t width,
    size_t height,
    size_t maxPixels
) {
    if (width == 0 || height == 0 || maxPixels == 0 || height > maxPixels) {
        return false;
    }
    return width <= maxPixels / height;
}

/*
 * Retained static layers are an optimization experiment. They must be
 * explicitly selected by the host, so a consumer cannot silently receive a
 * different compositing path merely by upgrading CangHui.
 */
static inline bool CangHuiSceneRetainedStaticLayerEnabled(const char *value) {
    return value != NULL && strcmp(value, "1") == 0;
}

#endif
