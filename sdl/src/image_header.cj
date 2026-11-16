package sdl

/**
 * Pixel dimensions read from an encoded image header, before any decode.
 *
 * Header sniffing lets the loader reject oversized inputs and plan a
 * display-sized decode without trusting the extension or allocating a surface.
 */
public struct ImageDimensions {
    public let width: Int64
    public let height: Int64

    public init(width: Int64, height: Int64) {
        if (width <= 0 || height <= 0) {
            throw CuiException("image-header: dimensions must be positive")
        }
        this.width = width
        this.height = height
    }
}

/**
 * Aspect-preserving fit of `source` into the spec's box. Never upscales, so a
 * thumbnail request can only shrink an image; a full-size spec returns the
 * source unchanged.
 */
public func imageTargetSize(source: ImageDimensions, spec: ImageLoadSpec): ImageDimensions {
    if (!spec.displaySized()) { return source }
    let boxWidth = if (spec.maxWidth > 0) { Int64(spec.maxWidth) } else { source.width }
    let boxHeight = if (spec.maxHeight > 0) { Int64(spec.maxHeight) } else { source.height }
    if (boxWidth >= source.width && boxHeight >= source.height) { return source }
    // Integer cross-multiplication keeps the comparison exact for large images.
    let widthLimited = boxWidth * source.height <= boxHeight * source.width
    var width = if (widthLimited) {
        boxWidth
    } else {
        source.width * boxHeight / source.height
    }
    var height = if (widthLimited) {
        source.height * boxWidth / source.width
    } else {
        boxHeight
    }
    if (width < 1) { width = 1 }
    if (height < 1) { height = 1 }
    if (width > source.width) { width = source.width }
    if (height > source.height) { height = source.height }
    ImageDimensions(width, height)
}

internal func imageHeaderDimensions(header: Array<UInt8>, format: ImageFileFormat): ImageDimensions {
    match (format) {
        case ImageFileFormat.Png => pngHeaderDimensions(header)
        case ImageFileFormat.Bmp => bmpHeaderDimensions(header)
        case ImageFileFormat.Jpeg => jpegHeaderDimensions(header)
        case ImageFileFormat.WebP => webpHeaderDimensions(header)
    }
}

internal func pngHeaderDimensions(header: Array<UInt8>): ImageDimensions {
    let signature: Array<UInt8> = [137, 80, 78, 71, 13, 10, 26, 10]
    if (header.size < 33) { throw CuiException("image-header: truncated PNG") }
    for (i in 0..8) {
        if (header[i] != signature[i]) { throw CuiException("image-header: invalid PNG signature") }
    }
    if (imageHeaderU32(header, 8, false) != 13 || imageHeaderU32(header, 12, false) != 1229472850) {
        throw CuiException("image-header: PNG must start with IHDR")
    }
    ImageDimensions(imageHeaderU32(header, 16, false), imageHeaderU32(header, 20, false))
}

internal func bmpHeaderDimensions(header: Array<UInt8>): ImageDimensions {
    if (header.size < 26 || header[0] != 66 || header[1] != 77) {
        throw CuiException("image-header: invalid BMP header")
    }
    let dib = imageHeaderU32(header, 14, true)
    if (dib == 12) {
        return ImageDimensions(Int64(header[18]) + Int64(header[19]) * 256,
            Int64(header[20]) + Int64(header[21]) * 256)
    }
    if (dib != 40 && dib != 52 && dib != 56 && dib != 108 && dib != 124) {
        throw CuiException("image-header: unsupported BMP DIB")
    }
    if (header.size < 54) { throw CuiException("image-header: truncated BMP info") }
    var height = imageHeaderU32(header, 22, true)
    // Top-down DIB uses a signed negative height; width remains positive.
    if (height > 2147483647) { height = 4294967296 - height }
    ImageDimensions(imageHeaderU32(header, 18, true), height)
}

/** Walks JPEG marker segments until the first SOFn frame header (baseline or progressive). */
internal func jpegHeaderDimensions(header: Array<UInt8>): ImageDimensions {
    if (header.size < 4 || header[0] != 0xFF || header[1] != 0xD8) {
        throw CuiException("image-header: invalid JPEG signature")
    }
    var index: Int64 = 2
    while (index + 3 < header.size) {
        if (header[index] != 0xFF) {
            index += 1
            continue
        }
        while (index + 1 < header.size && header[index + 1] == 0xFF) { index += 1 }
        let marker = Int64(header[index + 1])
        let standalone = marker == 0xD8 || marker == 0xD9 || marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)
        if (standalone) {
            index += 2
            continue
        }
        if (index + 3 >= header.size) { break }
        let length = Int64(header[index + 2]) * 256 + Int64(header[index + 3])
        if (length < 2) { throw CuiException("image-header: invalid JPEG segment length") }
        let isFrameHeader = marker >= 0xC0 && marker <= 0xCF &&
            marker != 0xC4 && marker != 0xC8 && marker != 0xCC
        if (isFrameHeader) {
            if (index + 8 >= header.size) { throw CuiException("image-header: truncated JPEG frame header") }
            let height = Int64(header[index + 5]) * 256 + Int64(header[index + 6])
            let width = Int64(header[index + 7]) * 256 + Int64(header[index + 8])
            return ImageDimensions(width, height)
        }
        index += 2 + length
    }
    throw CuiException("image-header: JPEG frame size not found")
}

/** Handles the three WebP bitstreams: lossy `VP8 `, lossless `VP8L` and extended `VP8X`. */
internal func webpHeaderDimensions(header: Array<UInt8>): ImageDimensions {
    if (header.size < 20) { throw CuiException("image-header: truncated WebP") }
    if (!(header[0] == 82 && header[1] == 73 && header[2] == 70 && header[3] == 70 &&
        header[8] == 87 && header[9] == 69 && header[10] == 66 && header[11] == 80)) {
        throw CuiException("image-header: invalid WebP RIFF container")
    }
    if (header[12] == 86 && header[13] == 80 && header[14] == 56 && header[15] == 32) {
        // "VP8 ": 3-byte frame tag, then the 9D 01 2A start code.
        if (header.size < 30) { throw CuiException("image-header: truncated VP8 frame") }
        if (header[23] != 0x9D || header[24] != 0x01 || header[25] != 0x2A) {
            throw CuiException("image-header: invalid VP8 key frame")
        }
        let width = Int64(header[26]) + (Int64(header[27]) & 0x3F) * 256
        let height = Int64(header[28]) + (Int64(header[29]) & 0x3F) * 256
        return ImageDimensions(width, height)
    }
    if (header[12] == 86 && header[13] == 80 && header[14] == 56 && header[15] == 76) {
        // "VP8L": 0x2F signature, then 14-bit width and height, minus one.
        if (header.size < 25) { throw CuiException("image-header: truncated VP8L header") }
        if (header[20] != 0x2F) { throw CuiException("image-header: invalid VP8L signature") }
        let b0 = Int64(header[21])
        let b1 = Int64(header[22])
        let b2 = Int64(header[23])
        let b3 = Int64(header[24])
        let width = 1 + (((b1 & 0x3F) * 256) + b0)
        let height = 1 + (((b3 & 0x0F) * 1024) + (b2 * 4) + ((b1 & 0xC0) / 64))
        return ImageDimensions(width, height)
    }
    if (header[12] == 86 && header[13] == 80 && header[14] == 56 && header[15] == 88) {
        // "VP8X": 24-bit little-endian canvas size, minus one.
        if (header.size < 30) { throw CuiException("image-header: truncated VP8X header") }
        let width = 1 + imageHeaderU24(header, 24)
        let height = 1 + imageHeaderU24(header, 27)
        return ImageDimensions(width, height)
    }
    throw CuiException("image-header: unsupported WebP bitstream")
}

private func imageHeaderU32(bytes: Array<UInt8>, offset: Int64, little: Bool): Int64 {
    var value: Int64 = 0
    for (i in 0..4) {
        let index = if (little) { offset + 3 - i } else { offset + i }
        value = value * 256 + Int64(bytes[index])
    }
    value
}

private func imageHeaderU24(bytes: Array<UInt8>, offset: Int64): Int64 {
    Int64(bytes[offset]) + Int64(bytes[offset + 1]) * 256 + Int64(bytes[offset + 2]) * 65536
}
