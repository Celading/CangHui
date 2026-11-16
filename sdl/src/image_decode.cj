package sdl

/**
 * Decode specification for [Surface.load].
 *
 * A spec with a positive `maxWidth`/`maxHeight` asks for a display-sized
 * surface: the loader reads the header first, fits the image into the box
 * without upscaling, and returns the smaller surface. An all-zero spec keeps
 * the historical full-size behaviour.
 */
public struct ImageLoadSpec {
    public let maxWidth: Int32
    public let maxHeight: Int32

    public init(maxWidth!: Int32 = 0, maxHeight!: Int32 = 0) {
        if (maxWidth < 0 || maxHeight < 0) {
            throw CuiException("ImageLoadSpec: bounds must not be negative")
        }
        if (maxWidth > 65535 || maxHeight > 65535) {
            throw CuiException("ImageLoadSpec: bounds must stay within 65535")
        }
        this.maxWidth = maxWidth
        this.maxHeight = maxHeight
    }

    public static func fullSize(): ImageLoadSpec { ImageLoadSpec() }

    public static func display(maxWidth!: Int32 = 0, maxHeight!: Int32 = 0): ImageLoadSpec {
        ImageLoadSpec(maxWidth: maxWidth, maxHeight: maxHeight)
    }

    public func displaySized(): Bool { maxWidth > 0 || maxHeight > 0 }

    /** Stable cache suffix; empty for full-size loads so existing keys do not move. */
    public func cacheTag(): String {
        if (!displaySized()) { return "" }
        "d${maxWidth}x${maxHeight}"
    }
}

/** Cache key including the decode spec, so a thumbnail never shadows the full image. */
internal func imageLoadCacheKey(path: String, spec: ImageLoadSpec): String {
    if (!spec.displaySized()) { return path }
    "${path}|${spec.cacheTag()}"
}

/**
 * Human-readable decoder state for diagnostics and the settings surface:
 * `sdl_image: available` or `sdl_image: unavailable (<reason>)`.
 */
public func imageDecoderStatus(): String {
    let detail = imageDecoderDescription()
    if (detail.startsWith("available")) { "sdl_image: ${detail}" } else { "sdl_image: unavailable (${detail})" }
}
