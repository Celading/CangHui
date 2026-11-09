package canghui_harmony_min

import chui.{DesktopApp, WindowSpec}

/**
 * Harmony entry. The ArkTS side starts this through the consumer's NAPI module
 * after the XComponent surface is ready, passing the surface viewport and scale.
 *
 * The window/renderer backend is supplied by the Harmony provider (SDL3 OHOS
 * video backend over OHNativeWindow); this file only owns product layout.
 */
public func runHarmonySample(viewportWidth: Int32, viewportHeight: Int32, viewportScale: Float32): Unit {
    let app = DesktopApp(
        WindowSpec(
            "CangHui Harmony Sample",
            viewportWidth,
            viewportHeight,
            resizable: true,
            highDpi: true,
            scale: viewportScale,
            vsync: true
        )
    )
    app.run {
        sampleView()
    }
}
