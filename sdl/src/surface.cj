package sdl

public class Surface <: Resource {
    internal let ptr: CPointer<Unit>
    private let surfaceWidth: Int32
    private let surfaceHeight: Int32
    private var closed = false

    internal init(ptr: CPointer<Unit>, width!: Int32 = 0, height!: Int32 = 0) {
        this.ptr = ptr
        this.surfaceWidth = width
        this.surfaceHeight = height
    }

    /**
     * Decoded pixel width. `0` means the size was not recorded at construction,
     * which currently only happens for renderer-captured surfaces.
     */
    public func width(): Int32 { surfaceWidth }

    /** Decoded pixel height; see [width]. */
    public func height(): Int32 { surfaceHeight }

    /**
     * Throws `CuiException` when SDL cannot allocate an RGBA surface.
     */
    public static func create(width: Int32, height: Int32): Surface {
        let surface = unsafe { SDL_CreateSurface(width, height, SDL_PIXELFORMAT_RGBA32) }
        if (surface.isNull()) {
            throw CuiException("SDL_CreateSurface failed: ${lastSdlError()}")
        }
        Surface(surface, width: width, height: height)
    }

    public static func load(path: String): Surface {
        load(path, ImageLoadSpec.fullSize())
    }

    /**
     * Loads `path`, optionally downscaled into the spec's box.
     *
     * The header decides the source size before decoding, so an oversized image
     * is rejected instead of decoded, and a display-sized request never caches a
     * full-resolution surface. PNG/BMP use the in-tree loaders; JPEG/WebP need
     * the optional SDL_image provider and fail with `image-decoder-unavailable`
     * where it is absent.
     */
    public static func load(path: String, spec: ImageLoadSpec): Surface {
        loadSpecImage(path, imageFormatForLoad(path), spec, imageMemoryOptions, {_ => ()})
    }

    public static func loadBmp(path: String): Surface {
        loadWith(path, ImageFileFormat.Bmp)
    }

    public static func loadPng(path: String): Surface {
        loadWith(path, ImageFileFormat.Png)
    }

    public func clear(color: Color): Unit {
        ensureOpen()
        ensureSdl(unsafe {
            SDL_ClearSurface(
                ptr,
                Float32(color.r) / 255.0,
                Float32(color.g) / 255.0,
                Float32(color.b) / 255.0,
                Float32(color.a) / 255.0
            )
        }, "SDL_ClearSurface")
    }

    public func writePixel(x: Int32, y: Int32, color: Color): Unit {
        ensureOpen()
        ensureSdl(unsafe { SDL_WriteSurfacePixel(ptr, x, y, color.r, color.g, color.b, color.a) },
            "SDL_WriteSurfacePixel")
    }

    public func saveBmp(path: String): Unit {
        ensureOpen()
        let cPath = unsafe { LibC.mallocCString(path) }
        try (pathResource = cPath.asResource()) {
            ensureSdl(unsafe { SDL_SaveBMP(ptr, pathResource.value) }, "SDL_SaveBMP")
        }
    }

    /** Saves lossless PNG with SDL 3.4's built-in encoder; no external converter. */
    public func savePng(path: String): Unit {
        ensureOpen()
        let cPath = unsafe { LibC.mallocCString(path) }
        try (pathResource = cPath.asResource()) {
            ensureSdl(unsafe { SDL_SavePNG(ptr, pathResource.value) }, "SDL_SavePNG")
        }
    }

    /**
     * Copies the surface as tightly packed RGBA32 bytes, top row first, four bytes per
     * pixel. Empty when the surface has no drawable area.
     */
    public func rgbaBytes(): Array<UInt8> {
        ensureOpen()
        surfaceRgbaBytes(ptr)
    }

    public func isClosed(): Bool {
        closed
    }

    public func close(): Unit {
        if (closed) {
            return
        }
        closed = true
        unsafe {
            if (ptr.isNotNull()) {
                SDL_DestroySurface(ptr)
            }
        }
    }

    /**
     * Throws `CuiException` when a closed surface is reused.
     */
    private func ensureOpen(): Unit {
        if (closed) {
            throw CuiException("Surface is already closed.")
        }
    }
}

public enum ImageFileFormat {
    | Bmp
    | Png
    | Jpeg
    | WebP
}

public func imageFormatFromPath(path: String): ImageFileFormat {
    if (path.endsWith(".png") || path.endsWith(".PNG")) {
        ImageFileFormat.Png
    } else {
        ImageFileFormat.Bmp
    }
}

/**
 * Selects a decoder for a real image load and rejects unsupported extensions.
 * The legacy `imageFormatFromPath` fallback remains available for extensionless
 * capture paths; runtime image loads must not turn `.jpg` or `.svg` into a BMP
 * decode attempt with a misleading header error.
 */
internal func imageFormatForLoad(path: String): ImageFileFormat {
    let lower = path.toAsciiLower()
    if (lower.endsWith(".png")) { return ImageFileFormat.Png }
    if (lower.endsWith(".bmp")) { return ImageFileFormat.Bmp }
    if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) { return ImageFileFormat.Jpeg }
    if (lower.endsWith(".webp")) { return ImageFileFormat.WebP }
    let normalized = path.replace("\\", "/")
    let parts = normalized.split("/")
    let leaf = parts[parts.size - 1]
    if (leaf.contains(".")) {
        throw CuiException("unsupported image format; supported formats: .png, .bmp, .jpg, .jpeg, .webp")
    }
    imageFormatFromPath(path)
}

/**
 * Throws `CuiException` when SDL cannot load the requested image file.
 */
private func loadWith(path: String, format: ImageFileFormat): Surface {
    loadBudgetedImage(path, format, imageMemoryOptions, {_ => ()})
}
