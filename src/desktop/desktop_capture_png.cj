package chui.desktop

import sdl.{CuiException, Renderer, ImageFileFormat, imageFormatFromPath}

// Paired CUIC checks this source capability before requesting PNG directly.
internal let DESKTOP_PNG_PROTOCOL = "canghui.desktop-capture-png.v1"

internal func writeDesktopCapture(renderer: Renderer, path: String): Unit {
    match (imageFormatFromPath(path)) {
        case ImageFileFormat.Png => renderer.capturePng(path)
        case ImageFileFormat.Bmp => renderer.captureBmp(path)
        // Capture encodes PNG/BMP only; imageFormatFromPath never yields these,
        // so this is an exhaustiveness guard rather than a real route.
        case ImageFileFormat.Jpeg => throw CuiException("desktop capture supports .png and .bmp only")
        case ImageFileFormat.WebP => throw CuiException("desktop capture supports .png and .bmp only")
    }
}
