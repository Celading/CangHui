package sdl

public enum TextureBlendMode {
    | None
    | Blend
    | Add
    | Mod
    | Mul
}

public enum TextureFlip {
    | None
    | Horizontal
    | Vertical
    | Both
}

public struct TextureRenderOptions {
    public let source: ?Rect
    public let center: ?Point
    public let flip: TextureFlip

    public init(source!: ?Rect = None, center!: ?Point = None, flip!: TextureFlip = TextureFlip.None) {
        this.source = source
        this.center = center
        this.flip = flip
    }
}

public class Texture <: Resource {
    internal let ptr: CPointer<Unit>
    private let streaming: Bool
    private let yuv420p: Bool
    private var closed = false

    public let width: Float32
    public let height: Float32

    internal init(ptr: CPointer<Unit>, streaming!: Bool = false, yuv420p!: Bool = false) {
        this.ptr = ptr
        this.streaming = streaming
        this.yuv420p = yuv420p
        var w: Float32 = 0.0
        var h: Float32 = 0.0
        ensureSdl(unsafe { SDL_GetTextureSize(ptr, inout w, inout h) }, "SDL_GetTextureSize")
        this.width = w
        this.height = h
    }

    public func size(): Size {
        Size(width, height)
    }

    public func setColorMod(color: Color): Unit {
        ensureOpen()
        ensureSdl(unsafe { SDL_SetTextureColorMod(ptr, color.r, color.g, color.b) }, "SDL_SetTextureColorMod")
    }

    public func setAlpha(alpha: Int64): Unit {
        ensureOpen()
        ensureSdl(unsafe { SDL_SetTextureAlphaMod(ptr, toChannel(alpha)) }, "SDL_SetTextureAlphaMod")
    }

    public func setBlendMode(mode: TextureBlendMode): Unit {
        ensureOpen()
        ensureSdl(unsafe { SDL_SetTextureBlendMode(ptr, blendModeCode(mode)) }, "SDL_SetTextureBlendMode")
    }

    /** Convenience boundary that does not leak enum constructors into importing packages. */
    public func setAlphaBlending(enabled: Bool): Unit {
        setBlendMode(if (enabled) { TextureBlendMode.Blend } else { TextureBlendMode.None })
    }

    /** Replaces the pixels of an RGBA32 streaming texture during the renderer-owner frame. */
    public func updateRgba(pixels: CPointer<UInt8>, pitch: Int32): Unit {
        ensureOpen()
        if (!streaming) {
            throw CuiException("Only a streaming texture can accept pixel updates.")
        }
        if (yuv420p) {
            throw CuiException("Cannot upload RGBA pixels into a YUV420P streaming texture.")
        }
        validateStreamingPixels(pixels, Int32(width), pitch)
        ensureSdl(unsafe { SDL_UpdateTexture(ptr, CPointer<SdlRect>(), pixels, pitch) }, "SDL_UpdateTexture")
    }

    /**
     * Borrows RGBA32 bytes only for the synchronous SDL upload. The runtime may pin or
     * copy during acquisition; no explicit second malloc/copy or retained pointer is used.
     */
    public func updateRgba(pixels: Array<UInt8>, pitch: Int32): Unit {
        ensureOpen()
        if (!streaming) { throw CuiException("Only a streaming texture can accept pixel updates.") }
        if (yuv420p) { throw CuiException("Cannot upload RGBA pixels into a YUV420P streaming texture.") }
        let _ = validateStreamingArrayPixels(
            pixels, Int32(width), Int32(height), pitch)
        unsafe {
            var borrowed = acquireArrayRawData(pixels)
            try { updateRgba(borrowed.pointer, pitch) }
            finally { releaseArrayRawData(borrowed) }
        }
    }

    /** Replaces planar IYUV (Y, U, V) planes of a YUV420P streaming texture during the renderer-owner frame. */
    public func updateYuv420p(
        yPlane: CPointer<UInt8>,
        yPitch: Int32,
        uPlane: CPointer<UInt8>,
        uPitch: Int32,
        vPlane: CPointer<UInt8>,
        vPitch: Int32
    ): Unit {
        ensureOpen()
        if (!streaming) {
            throw CuiException("Only a streaming texture can accept pixel updates.")
        }
        if (!yuv420p) {
            throw CuiException("Cannot upload YUV420P planes into a non-YUV420P streaming texture.")
        }
        validateStreamingYuvPlanes(yPlane, yPitch, uPlane, uPitch, vPlane, vPitch, Int32(width), Int32(height))
        ensureSdl(
            unsafe {
                SDL_UpdateYUVTexture(ptr, CPointer<SdlRect>(), yPlane, yPitch, uPlane, uPitch, vPlane, vPitch)
            },
            "SDL_UpdateYUVTexture"
        )
    }

    /**
     * Uploads tightly-packed planar IYUV (Y = W*H, U = W*H/4, V = W*H/4) bytes directly to GPU
     * via SDL_UpdateYUVTexture with zero intermediate RGBA conversion or buffer copy.
     */
    public func updateYuv420p(yuv: Array<UInt8>): Unit {
        ensureOpen()
        if (!streaming) {
            throw CuiException("Only a streaming texture can accept pixel updates.")
        }
        if (!yuv420p) {
            throw CuiException("Cannot upload YUV420P planes into a non-YUV420P streaming texture.")
        }
        let w = Int32(width)
        let h = Int32(height)
        let (ySize, uvSize) = validateStreamingYuvArray(yuv, w, h)
        let yPitch = w
        let uvPitch = w / 2
        unsafe {
            var borrowed = acquireArrayRawData(yuv)
            try {
                let yPtr = borrowed.pointer
                let uPtr = borrowed.pointer + ySize
                let vPtr = borrowed.pointer + (ySize + uvSize)
                updateYuv420p(yPtr, yPitch, uPtr, uvPitch, vPtr, uvPitch)
            } finally {
                releaseArrayRawData(borrowed)
            }
        }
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
                SDL_DestroyTexture(ptr)
            }
        }
    }

    /**
     * Throws `CuiException` when a closed texture is reused.
     */
    private func ensureOpen(): Unit {
        if (closed) {
            throw CuiException("Texture is already closed.")
        }
    }
}

extend Renderer {
    /** Creates an exact-pixel RGBA32 texture for decoded or generated frame delivery. */
    public func createStreamingRgbaTexture(pixelWidth: Int32, pixelHeight: Int32): Texture {
        validateStreamingSize(pixelWidth, pixelHeight)
        if (ptr.isNull()) {
            throw CuiException("A headless renderer cannot create a streaming texture.")
        }
        let raw = unsafe {
            SDL_CreateTexture(ptr, SDL_PIXELFORMAT_RGBA32, SDL_TEXTUREACCESS_STREAMING, pixelWidth, pixelHeight)
        }
        if (raw.isNull()) {
            throw CuiException("SDL_CreateTexture streaming failed: ${lastSdlError()}")
        }
        let _ = unsafe { SDL_SetTextureScaleMode(raw, SDL_SCALEMODE_LINEAR) }
        let _ = unsafe { SDL_SetTextureBlendMode(raw, SDL_BLENDMODE_NONE) }
        try { Texture(raw, streaming: true, yuv420p: false) }
        catch (error: Exception) { unsafe { SDL_DestroyTexture(raw) }; throw error }
    }

    /** Creates an exact-pixel planar IYUV (YUV420P) streaming texture for hardware-accelerated video delivery. */
    public func createStreamingYuv420pTexture(pixelWidth: Int32, pixelHeight: Int32): Texture {
        validateStreamingYuvSize(pixelWidth, pixelHeight)
        if (ptr.isNull()) {
            throw CuiException("A headless renderer cannot create a streaming texture.")
        }
        let raw = unsafe {
            SDL_CreateTexture(ptr, SDL_PIXELFORMAT_IYUV, SDL_TEXTUREACCESS_STREAMING, pixelWidth, pixelHeight)
        }
        if (raw.isNull()) {
            throw CuiException("SDL_CreateTexture YUV420P streaming failed: ${lastSdlError()}")
        }
        let _ = unsafe { SDL_SetTextureScaleMode(raw, SDL_SCALEMODE_LINEAR) }
        let _ = unsafe { SDL_SetTextureBlendMode(raw, SDL_BLENDMODE_NONE) }
        try { Texture(raw, streaming: true, yuv420p: true) }
        catch (error: Exception) { unsafe { SDL_DestroyTexture(raw) }; throw error }
    }

    /** Creates an RGBA render-target texture at the renderer's current logical scale. */
    public func createTargetTexture(logicalWidth: Float32, logicalHeight: Float32): Texture {
        if (logicalWidth <= 0.0 || logicalHeight <= 0.0) {
            throw CuiException("Target texture dimensions must be greater than 0.")
        }
        if (ptr.isNull()) {
            throw CuiException("A headless renderer cannot create a target texture.")
        }
        let pixelWidth = Int32(max(1.0, logicalWidth * currentScaleX()) + 0.5)
        let pixelHeight = Int32(max(1.0, logicalHeight * currentScaleY()) + 0.5)
        let raw = unsafe {
            SDL_CreateTexture(ptr, SDL_PIXELFORMAT_RGBA8888, SDL_TEXTUREACCESS_TARGET, pixelWidth, pixelHeight)
        }
        if (raw.isNull()) {
            throw CuiException("SDL_CreateTexture target failed: ${lastSdlError()}")
        }
        let _ = unsafe { SDL_SetTextureScaleMode(raw, SDL_SCALEMODE_LINEAR) }
        let _ = unsafe { SDL_SetTextureBlendMode(raw, SDL_BLENDMODE_BLEND) }
        try {
            Texture(raw)
        } catch (error: Exception) {
            // Texture construction queries the native size and may reject. Until construction
            // succeeds the raw allocation is still owned here.
            unsafe { SDL_DestroyTexture(raw) }
            throw error
        }
    }

    /** Draws one logical frame into `texture`, restoring the previous target and scale. */
    public func renderToTexture(
        texture: Texture,
        logicalWidth: Float32,
        logicalHeight: Float32,
        clearColor: Color,
        draw: () -> Unit
    ): Unit {
        renderToTextureTarget(
            texture, logicalWidth, logicalHeight, Some(clearColor), draw)
    }

    /**
     * Continues drawing into an existing target without clearing it. This low-level
     * primitive is used by transactional retained executors after they copied the
     * previously committed frame exactly once; ordinary applications should use the
     * clearing `renderToTexture` API.
     */
    public func renderToTexturePreserving(
        texture: Texture,
        logicalWidth: Float32,
        logicalHeight: Float32,
        draw: () -> Unit
    ): Unit {
        renderToTextureTarget(texture, logicalWidth, logicalHeight, None<Color>, draw)
    }

    private func renderToTextureTarget(
        texture: Texture,
        logicalWidth: Float32,
        logicalHeight: Float32,
        clearColor: ?Color,
        draw: () -> Unit
    ): Unit {
        if (texture.isClosed()) {
            throw CuiException("Cannot render into a closed texture.")
        }
        if (logicalWidth <= 0.0 || logicalHeight <= 0.0) {
            throw CuiException("Target texture logical dimensions must be greater than 0.")
        }
        if (ptr.isNull()) {
            return
        }
        let previousTarget = unsafe { SDL_GetRenderTarget(ptr) }
        let previousScaleX = currentScaleX()
        let previousScaleY = currentScaleY()
        let previousClips = snapshotClipStack()
        try {
            ensureSdl(unsafe { SDL_SetRenderTarget(ptr, texture.ptr) }, "SDL_SetRenderTarget")
            setScale(texture.width / logicalWidth, texture.height / logicalHeight)
            resetClipStack()
            match (clearColor) {
                case Some(value) => clear(value)
                case None => ()
            }
            draw()
        } finally {
            let _ = unsafe { SDL_SetRenderTarget(ptr, previousTarget) }
            setScale(previousScaleX, previousScaleY)
            restoreClipStack(previousClips)
        }
    }

    /**
     * Throws `CuiException` when the source surface is closed or SDL cannot create a texture.
     */
    public func textureFromSurface(surface: Surface): Texture {
        if (surface.isClosed()) {
            throw CuiException("Cannot create texture from a closed surface.")
        }
        let texture = unsafe { SDL_CreateTextureFromSurface(ptr, surface.ptr) }
        if (texture.isNull()) {
            throw CuiException("SDL_CreateTextureFromSurface failed: ${lastSdlError()}")
        }
        try { Texture(texture) }
        catch (error: Exception) { unsafe { SDL_DestroyTexture(texture) }; throw error }
    }

    /**
     * Throws `CuiException` when SDL cannot load the image or create a texture from it.
     */
    public func loadTexture(path: String): Texture {
        let surface = Surface.load(path)
        try { textureFromSurface(surface) }
        finally { surface.close() }
    }

    /**
     * Throws `CuiException` when the texture is closed or SDL cannot render it.
     */
    public func texture(texture: Texture, destination: Rect, source!: ?Rect = None): Unit {
        if (texture.isClosed()) {
            throw CuiException("Cannot render a closed texture.")
        }
        let sourceData = match (source) {
            case Some(rect) => ",\"source\":{" + drawIrRect(rect) + "}"
            case None => ""
        }
        recordDrawIr("resource.texture", drawIrRect(destination) +
            ",\"intrinsicWidth\":" + texture.width.toString() +
            ",\"intrinsicHeight\":" + texture.height.toString() + sourceData)
        var dst = destination.toSdlFRect()
        match (source) {
            case Some(rect) =>
                var src = rect.toSdlFRect()
                ensureSdl(unsafe { SDL_RenderTexture(ptr, texture.ptr, inout src, inout dst) }, "SDL_RenderTexture")
            case None => ensureSdl(unsafe { SDL_RenderTexture(ptr, texture.ptr, CPointer<SdlFRect>(), inout dst) },
                "SDL_RenderTexture")
        }
    }

    /**
     * Throws `CuiException` when the texture is closed or SDL cannot render it.
     */
    public func textureRotated(
        texture: Texture,
        destination: Rect,
        angle: Float64,
        options!: TextureRenderOptions = TextureRenderOptions()
    ): Unit {
        if (texture.isClosed()) {
            throw CuiException("Cannot render a closed texture.")
        }
        var dst = destination.toSdlFRect()
        match ((options.source, options.center)) {
            case (Some(srcRect), Some(centerPoint)) =>
                var src = srcRect.toSdlFRect()
                var pivot = centerPoint.toSdlFPoint()
                ensureSdl(unsafe {
                    SDL_RenderTextureRotated(ptr, texture.ptr, inout src, inout dst, angle, inout pivot,
                        flipCode(options.flip))
                }, "SDL_RenderTextureRotated")
            case (Some(srcRect), None) =>
                var src = srcRect.toSdlFRect()
                ensureSdl(unsafe {
                    SDL_RenderTextureRotated(ptr, texture.ptr, inout src, inout dst, angle, CPointer<SdlFPoint>(),
                        flipCode(options.flip))
                }, "SDL_RenderTextureRotated")
            case (None, Some(centerPoint)) =>
                var pivot = centerPoint.toSdlFPoint()
                ensureSdl(unsafe {
                    SDL_RenderTextureRotated(ptr, texture.ptr, CPointer<SdlFRect>(), inout dst, angle, inout pivot,
                        flipCode(options.flip))
                }, "SDL_RenderTextureRotated")
            case (None, None) => ensureSdl(unsafe {
                SDL_RenderTextureRotated(
                    ptr,
                    texture.ptr,
                    CPointer<SdlFRect>(),
                    inout dst,
                    angle,
                    CPointer<SdlFPoint>(),
                    flipCode(options.flip)
                )
            }, "SDL_RenderTextureRotated")
        }
    }
}

internal func validateStreamingSize(width: Int32, height: Int32): Unit {
    if (width <= 0 || height <= 0) {
        throw CuiException("Streaming texture dimensions must be greater than 0.")
    }
}

internal func validateStreamingYuvSize(width: Int32, height: Int32): Unit {
    if (width <= 0 || height <= 0 || (width & 1) != 0 || (height & 1) != 0) {
        throw CuiException("YUV420P streaming texture dimensions must be positive even numbers.")
    }
}

internal func validateStreamingYuvPlanes(
    yPlane: CPointer<UInt8>,
    yPitch: Int32,
    uPlane: CPointer<UInt8>,
    uPitch: Int32,
    vPlane: CPointer<UInt8>,
    vPitch: Int32,
    width: Int32,
    height: Int32
): Unit {
    validateStreamingYuvSize(width, height)
    if (yPlane.isNull() || uPlane.isNull() || vPlane.isNull()) {
        throw CuiException("YUV420P streaming texture planes must not be null.")
    }
    let uvWidth = width / 2
    if (yPitch < width || uPitch < uvWidth || vPitch < uvWidth) {
        throw CuiException("YUV420P streaming texture pitch must cover each plane row.")
    }
}

internal func validateStreamingYuvArray(
    yuv: Array<UInt8>,
    width: Int32,
    height: Int32
): (Int64, Int64) {
    validateStreamingYuvSize(width, height)
    let w = Int64(width)
    let h = Int64(height)
    if (w > Int64.Max / h) {
        throw CuiException("YUV420P streaming texture plane byte count overflowed.")
    }
    let ySize = w * h
    let uvSize = (w / 2) * (h / 2)
    let required = ySize + uvSize * 2
    if (yuv.size < required) {
        throw CuiException("YUV420P streaming texture buffer is smaller than W*H*3/2.")
    }
    (ySize, uvSize)
}

internal func validateStreamingPixels(pixels: CPointer<UInt8>, width: Int32, pitch: Int32): Unit {
    if (pixels.isNull()) {
        throw CuiException("Streaming texture pixels must not be null.")
    }
    if (width <= 0 || Int64(pitch) < Int64(width) * 4) {
        throw CuiException("Streaming texture pitch must cover one RGBA32 row.")
    }
}

internal func validateStreamingArrayPixels(
    pixels: Array<UInt8>,
    width: Int32,
    height: Int32,
    pitch: Int32
): Int64 {
    if (width <= 0 || height <= 0) {
        throw CuiException("Streaming texture dimensions must be greater than 0.")
    }
    let minimumPitch = Int64(width) * 4
    if (pitch <= 0 || Int64(pitch) < minimumPitch) {
        throw CuiException("Streaming texture pitch must cover one RGBA32 row.")
    }
    let rowBytes = Int64(pitch)
    let rows = Int64(height)
    if (rowBytes > Int64.Max / rows) {
        throw CuiException("Streaming texture pixel byte count overflowed.")
    }
    let required = rowBytes * rows
    if (pixels.size < required) {
        throw CuiException("Streaming texture pixels do not cover every row.")
    }
    required
}

private func blendModeCode(mode: TextureBlendMode): UInt32 {
    match (mode) {
        case TextureBlendMode.None => UInt32(0)
        case TextureBlendMode.Blend => UInt32(1)
        case TextureBlendMode.Add => UInt32(2)
        case TextureBlendMode.Mod => UInt32(4)
        case TextureBlendMode.Mul => UInt32(8)
    }
}

private func flipCode(flip: TextureFlip): Int32 {
    match (flip) {
        case TextureFlip.None => 0
        case TextureFlip.Horizontal => 1
        case TextureFlip.Vertical => 2
        case TextureFlip.Both => 3
    }
}

private func toChannel(value: Int64): UInt8 {
    if (value < 0) {
        UInt8(0)
    } else if (value > 255) {
        UInt8(255)
    } else {
        UInt8(value)
    }
}
