package sdl

@Test
func imageFormatFromPathSelectsPngCaseInsensitively(): Unit {
    @Expect(isPng(imageFormatFromPath("badge.png")))
    @Expect(isPng(imageFormatFromPath("BADGE.PNG")))
}

@Test
func imageFormatFromPathDefaultsToBmp(): Unit {
    @Expect(isBmp(imageFormatFromPath("badge.bmp")))
    @Expect(isBmp(imageFormatFromPath("badge")))
}

@Test
func imageFormatForLoadRoutesJpegAndWebpAndRejectsTheRest(): Unit {
    @Expect(isJpeg(imageFormatForLoad("photo.jpg")))
    @Expect(isJpeg(imageFormatForLoad("photo.jpeg")))
    @Expect(isWebp(imageFormatForLoad("photo.webp")))
    expectUnsupportedImage("icon.svg")
    expectUnsupportedImage("texture.tiff")
}

private func expectUnsupportedImage(path: String): Unit {
    var rejected = false
    try { let _ = imageFormatForLoad(path) }
    catch (error: CuiException) {
        rejected = error.message.contains("unsupported image format") &&
            error.message.contains(".png") && error.message.contains(".bmp") &&
            error.message.contains(".webp")
    }
    @Expect(rejected)
}

private func isJpeg(format: ImageFileFormat): Bool {
    match (format) {
        case ImageFileFormat.Jpeg => true
        case ImageFileFormat.Bmp => false
        case ImageFileFormat.Png => false
        case ImageFileFormat.WebP => false
    }
}

private func isWebp(format: ImageFileFormat): Bool {
    match (format) {
        case ImageFileFormat.WebP => true
        case ImageFileFormat.Bmp => false
        case ImageFileFormat.Png => false
        case ImageFileFormat.Jpeg => false
    }
}

private func isPng(format: ImageFileFormat): Bool {
    match (format) {
        case ImageFileFormat.Png => true
        case ImageFileFormat.Bmp => false
        case ImageFileFormat.Jpeg => false
        case ImageFileFormat.WebP => false
    }
}

private func isBmp(format: ImageFileFormat): Bool {
    match (format) {
        case ImageFileFormat.Bmp => true
        case ImageFileFormat.Png => false
        case ImageFileFormat.Jpeg => false
        case ImageFileFormat.WebP => false
    }
}
