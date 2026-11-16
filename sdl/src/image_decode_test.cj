package sdl

import std.collection.ArrayList
import std.fs.exists

private func imageBytes(values: Array<Int64>): Array<UInt8> {
    let bytes = ArrayList<UInt8>()
    for (value in values) {
        bytes.add(UInt8(value))
    }
    bytes.toArray()
}

private func jpegHeader(width: Int64, height: Int64): Array<UInt8> {
    let bytes = ArrayList<UInt8>()
    for (value in [0xFF, 0xD8]) { bytes.add(UInt8(value)) }
    // APP0 before the frame header: the parser must walk segment lengths.
    for (value in [0xFF, 0xE0, 0x00, 0x10]) { bytes.add(UInt8(value)) }
    for (_ in 0..14) { bytes.add(0) }
    for (value in [0xFF, 0xC0, 0x00, 0x11, 0x08, height / 256, height % 256,
        width / 256, width % 256]) {
        bytes.add(UInt8(value))
    }
    for (_ in 0..9) { bytes.add(0) }
    bytes.toArray()
}

private func webpHeader(chunk: String, values: Array<Int64>): Array<UInt8> {
    let header = ArrayList<UInt8>()
    for (value in [82, 73, 70, 70]) { header.add(UInt8(value)) }
    for (_ in 0..4) { header.add(0) }
    for (value in [87, 69, 66, 80]) { header.add(UInt8(value)) }
    for (value in chunk.toRuneArray()) { header.add(UInt8(UInt32(value))) }
    for (_ in 0..4) { header.add(0) }
    for (value in values) { header.add(UInt8(value)) }
    header.toArray()
}

@Test
func jpegHeaderDimensionsSkipLeadingSegments(): Unit {
    let size = imageHeaderDimensions(jpegHeader(800, 600), ImageFileFormat.Jpeg)
    @Expect(size.width, 800)
    @Expect(size.height, 600)
}

@Test
func webpHeaderDimensionsCoverLossyLosslessAndExtended(): Unit {
    // VP8 key frame: 16-bit dimensions after the 9D 01 2A start code.
    let lossy = webpHeader("VP8 ", [0, 0, 0, 0x9D, 0x01, 0x2A, 0x40, 0x02, 0x2D, 0x01])
    let lossySize = imageHeaderDimensions(lossy, ImageFileFormat.WebP)
    @Expect(lossySize.width, 576)
    @Expect(lossySize.height, 301)
    // VP8L: 14-bit width/height minus one, packed across four bytes.
    let lossless = webpHeader("VP8L", [0x2F, 99, 64, 12, 0])
    let losslessSize = imageHeaderDimensions(lossless, ImageFileFormat.WebP)
    @Expect(losslessSize.width, 100)
    @Expect(losslessSize.height, 50)
    // VP8X: 24-bit little-endian canvas size minus one.
    let extended = webpHeader("VP8X", [0, 0, 0, 0, 0x1F, 0x03, 0x00, 0x57, 0x02, 0x00])
    let extendedSize = imageHeaderDimensions(extended, ImageFileFormat.WebP)
    @Expect(extendedSize.width, 800)
    @Expect(extendedSize.height, 600)
}

@Test
func targetSizeFitsTheBoxWithoutUpscaling(): Unit {
    let wide = imageTargetSize(ImageDimensions(3840, 2160), ImageLoadSpec.display(maxWidth: 512, maxHeight: 384))
    @Expect(wide.width, 512)
    @Expect(wide.height, 288)
    let tall = imageTargetSize(ImageDimensions(1000, 4000), ImageLoadSpec.display(maxWidth: 200, maxHeight: 200))
    @Expect(tall.width, 50)
    @Expect(tall.height, 200)
    let singleAxis = imageTargetSize(ImageDimensions(1000, 500), ImageLoadSpec.display(maxHeight: 100))
    @Expect(singleAxis.width, 200)
    @Expect(singleAxis.height, 100)
    let small = imageTargetSize(ImageDimensions(300, 200), ImageLoadSpec.display(maxWidth: 512, maxHeight: 512))
    @Expect(small.width, 300)
    @Expect(small.height, 200)
    let full = imageTargetSize(ImageDimensions(300, 200), ImageLoadSpec.fullSize())
    @Expect(full.width, 300)
    @Expect(full.height, 200)
}

@Test
func loadSpecKeepsThumbnailAndFullSizeKeysApart(): Unit {
    @Expect(ImageLoadSpec.fullSize().displaySized(), false)
    @Expect(ImageLoadSpec.fullSize().cacheTag(), "")
    let display = ImageLoadSpec.display(maxWidth: 512, maxHeight: 384)
    @Expect(display.displaySized(), true)
    @Expect(display.cacheTag(), "d512x384")
    @Expect(imageLoadCacheKey("a.png", ImageLoadSpec.fullSize()), "a.png")
    @Expect(imageLoadCacheKey("a.png", display), "a.png|d512x384")
    var rejected = false
    try { let _ = ImageLoadSpec(maxWidth: -1) } catch (_: CuiException) { rejected = true }
    @Expect(rejected, true)
}

private func imageFormatName(format: ImageFileFormat): String {
    match (format) {
        case ImageFileFormat.Bmp => "bmp"
        case ImageFileFormat.Png => "png"
        case ImageFileFormat.Jpeg => "jpeg"
        case ImageFileFormat.WebP => "webp"
    }
}

@Test
func loadFormatAcceptsJpegAndWebpExtensionsOnly(): Unit {
    @Expect(imageFormatName(imageFormatForLoad("photo.jpg")), "jpeg")
    @Expect(imageFormatName(imageFormatForLoad("photo.JPEG")), "jpeg")
    @Expect(imageFormatName(imageFormatForLoad("photo.webp")), "webp")
    for (name in ["icon.svg", "scan.tiff"]) {
        var rejected = false
        try { let _ = imageFormatForLoad(name) } catch (error: CuiException) {
            rejected = error.message.contains("unsupported image format") &&
                error.message.contains(".webp")
        }
        @Expect(rejected, true)
    }
}

@Test
func decoderStatusIsClassified(): Unit {
    let status = imageDecoderStatus()
    @Expect(status.startsWith("sdl_image: "), true)
}

@Test
func jpegLoadHonoursTheDisplaySpecWhenTheProviderIsPresent(): Unit {
    if (!imageDecoderStatus().startsWith("sdl_image: available")) { return }
    let fixture = "../proofs/20261024-canghui-ios-desktop-shell/ipad-mini-portrait.jpg"
    if (!exists(fixture)) { return }
    try (full = Surface.load(fixture)) {
        @Expect(full.width(), 1488)
        @Expect(full.height(), 2266)
        try (thumb = Surface.load(fixture, ImageLoadSpec.display(maxWidth: 96))) {
            @Expect(thumb.width(), 96)
            @Expect(thumb.height(), 146)
            @Expect(thumb.width() <= full.width(), true)
        }
    }
}

@Test
func oversizedEncodedImageIsRejectedBeforeDecode(): Unit {
    let fixture = "../images/gallery.jpg"
    if (!exists(fixture)) { return }
    var rejected = false
    try { let _ = Surface.load(fixture) } catch (error: CuiException) {
        rejected = error.message.startsWith("image-budget:")
    }
    @Expect(rejected, true)
}

@Test
func runtimeVersionReportsTheLoadedSdlBuild(): Unit {
    let version = sdlRuntimeVersion()
    @Expect(version.startsWith("3."), true)
    @Expect(sdlRuntimeRevision().contains("SDL-release-"), true)
}
