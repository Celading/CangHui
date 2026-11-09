/**
 * Consumer-owned native bridge for the CangHui Harmony XComponent sample.
 *
 * Two supported ways to hand a surface to CangHui:
 *
 * 1. SDL property path (used by the device-proven consumers): publish the
 *    OHNativeWindow plus width/height/scale as SDL global properties before the
 *    CangHui render loop starts. The Harmony provider's SDL3 OHOS backend picks
 *    them up and presents real pixels.
 * 2. Scene3D ingress ABI path: call the versioned C ABI from
 *    `native/include/CangHuiHarmonyXComponentHost.h` and drive a bound
 *    `NativeSurfaceRenderer` through `draw(frame)`.
 *
 * This file only shows (1) because it is the shortest working path. Products
 * with embedded Scene3D views should use (2) and keep the renderer bound.
 */
#include <cstdint>
#include <cstring>

#include "ace/xcomponent/native_interface_xcomponent.h"
#include "native_window/external_window.h"
#include <SDL3/SDL_properties.h>

namespace {
constexpr const char* kNativeWindowProperty = "canghui.ohos.native_window";
constexpr const char* kSurfaceWidthProperty = "canghui.ohos.surface_width";
constexpr const char* kSurfaceHeightProperty = "canghui.ohos.surface_height";
constexpr const char* kSurfaceScaleProperty = "canghui.ohos.surface_scale";

OH_NativeXComponent* gComponent = nullptr;
OHNativeWindow* gWindow = nullptr;
int64_t gGeneration = 0;

void PublishSurface(OHNativeWindow* window, int32_t width, int32_t height, float scale) {
    SDL_PropertiesID properties = SDL_GetGlobalProperties();
    SDL_SetPointerProperty(properties, kNativeWindowProperty, window);
    SDL_SetNumberProperty(properties, kSurfaceWidthProperty, width);
    SDL_SetNumberProperty(properties, kSurfaceHeightProperty, height);
    SDL_SetFloatProperty(properties, kSurfaceScaleProperty, scale);
}

void ClearSurface() {
    SDL_PropertiesID properties = SDL_GetGlobalProperties();
    SDL_ClearProperty(properties, kNativeWindowProperty);
    SDL_ClearProperty(properties, kSurfaceWidthProperty);
    SDL_ClearProperty(properties, kSurfaceHeightProperty);
    SDL_ClearProperty(properties, kSurfaceScaleProperty);
}
}  // namespace

// Called from the ArkTS XComponent callbacks. `window` is the XComponent's
// OHNativeWindow; it is stable only for the current surface generation.
extern "C" void canghuiSampleSurfaceCreated(void* rawComponent, void* rawWindow) {
    if (rawComponent == nullptr || rawWindow == nullptr) {
        return;
    }
    gComponent = static_cast<OH_NativeXComponent*>(rawComponent);
    gWindow = static_cast<OHNativeWindow*>(rawWindow);
    uint64_t width = 0;
    uint64_t height = 0;
    if (OH_NativeXComponent_GetXComponentSize(gComponent, gWindow, &width, &height) !=
        OH_NATIVEXCOMPONENT_RESULT_SUCCESS) {
        width = 0;
        height = 0;
    }
    gGeneration += 1;
    PublishSurface(gWindow, static_cast<int32_t>(width), static_cast<int32_t>(height), /*scale=*/1.0f);
}

extern "C" void canghuiSampleSurfaceChanged(int32_t width, int32_t height, float scale) {
    if (gWindow == nullptr) {
        return;
    }
    gGeneration += 1;
    PublishSurface(gWindow, width, height, scale);
}

extern "C" void canghuiSampleSurfaceDestroyed() {
    ClearSurface();
    gWindow = nullptr;
    gComponent = nullptr;
    gGeneration += 1;
}

// Alternative: resolve a window from a raw surface id, for hosts that only
// receive the id (for example outside an XComponent callback).
extern "C" int32_t canghuiSampleAttachFromSurfaceId(uint64_t surfaceId) {
    OHNativeWindow* window = nullptr;
    if (OH_NativeWindow_CreateNativeWindowFromSurfaceId(surfaceId, &window) != 0 || window == nullptr) {
        return -1;
    }
    gWindow = window;
    gGeneration += 1;
    PublishSurface(window, 0, 0, 1.0f);
    return 0;
}
