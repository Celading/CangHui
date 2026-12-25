package sdl

@When[os == "macOS"]
@Test
func yuvStreamingTextureUsesHardwareMetalRenderer(): Unit {
    let window = SdlWindow(WindowSpec("Metal driver check", 8, 8, supersample: 1))
    try {
        let name = window.renderer.driverName()
        @Expect(name == "metal")
        let texture = window.renderer.createStreamingYuv420pTexture(4, 2)
        let target = window.renderer.createTargetTexture(4.0, 2.0)
        try {
            let yuv = Array<UInt8>(12, {_ => UInt8(128)})
            texture.updateYuv420p(yuv)
            window.renderer.renderToTexture(target, 4.0, 2.0, Color.rgb(0, 0, 0)) {
                window.renderer.texture(texture, Rect(0.0, 0.0, 4.0, 2.0))
                try (surface = window.renderer.captureSurface()) {
                    var red: UInt8 = 0; var green: UInt8 = 0; var blue: UInt8 = 0; var alpha: UInt8 = 0
                    @Expect(unsafe { SDL_ReadSurfacePixel(surface.ptr, 1, 1,
                        inout red, inout green, inout blue, inout alpha) })
                    let r = Int64(red); let g = Int64(green); let b = Int64(blue)
                    @Expect(r >= 110 && r <= 146)
                    @Expect(g >= 110 && g <= 146)
                    @Expect(b >= 110 && b <= 146)
                }
            }
        } finally {
            texture.close()
            target.close()
        }
    } finally {
        window.close()
    }
}
