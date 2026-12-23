package sdl

@Test
func rgbaBytesReturnsTightlyPackedRgbaInRowOrder(): Unit {
    try (surface = Surface.create(2, 2)) {
        surface.clear(Color.rgb(12, 34, 56))
        surface.writePixel(1, 0, Color.rgba(90, 80, 70, 64))
        let bytes = surface.rgbaBytes()
        @Expect(bytes.size, 16)
        // Row 0: (0,0) opaque 12,34,56 then (1,0) 90,80,70,64
        @Expect(bytes[0], UInt8(12))
        @Expect(bytes[1], UInt8(34))
        @Expect(bytes[2], UInt8(56))
        @Expect(bytes[3], UInt8(255))
        @Expect(bytes[4], UInt8(90))
        @Expect(bytes[5], UInt8(80))
        @Expect(bytes[6], UInt8(70))
        @Expect(bytes[7], UInt8(64))
        // Row 1 is the cleared colour again.
        @Expect(bytes[12], UInt8(12))
        @Expect(bytes[15], UInt8(255))
    }
}

@Test
func headlessRendererCaptureRgbaIsEmptyAndClosedSurfaceRejects(): Unit {
    @Expect(Renderer.headless().captureRgba().size, 0)
    let surface = Surface.create(1, 1)
    surface.close()
    var rejected = false
    try { let _ = surface.rgbaBytes() } catch (_: CuiException) { rejected = true }
    @Expect(rejected)
}
