package sdl

@Test
func textureRenderOptionsUseSafeDefaults(): Unit {
    let options = TextureRenderOptions()

    @Expect(isNoSource(options.source))
    @Expect(isNoCenter(options.center))
    @Expect(isNoFlip(options.flip))
}

@Test
func textureRenderOptionsKeepExplicitFlip(): Unit {
    let options = TextureRenderOptions(flip: TextureFlip.Horizontal)

    @Expect(isHorizontalFlip(options.flip))
}

@Test
func streamingTextureValidationRejectsInvalidDimensions(): Unit {
    try {
        validateStreamingSize(0, 720)
        @Expect(false)
    } catch (e: CuiException) {
        @Expect(e.message.contains("dimensions"))
    }
}

@Test
func streamingTextureValidationRejectsShortPitch(): Unit {
    let pixel = unsafe { LibC.malloc<UInt8>() }
    try (resource = pixel.asResource()) {
        try {
            validateStreamingPixels(resource.value, 16, 63)
            @Expect(false)
        } catch (e: CuiException) {
            @Expect(e.message.contains("pitch"))
        }
        validateStreamingPixels(resource.value, 16, 64)
    }
}

@Test
func streamingTextureArrayValidationRequiresCompleteRows(): Unit {
    @Expect(validateStreamingArrayPixels(
        Array<UInt8>(32, {_ => UInt8(0)}), 2, 4, 8), Int64(32))

    var shortRejected = false
    try {
        let _ = validateStreamingArrayPixels(
            Array<UInt8>(31, {_ => UInt8(0)}), 2, 4, 8)
    } catch (error: CuiException) {
        shortRejected = error.message.contains("every row")
    }
    @Expect(shortRejected)

    var pitchRejected = false
    try {
        let _ = validateStreamingArrayPixels(
            Array<UInt8>(32, {_ => UInt8(0)}), 2, 4, 7)
    } catch (error: CuiException) {
        pitchRejected = error.message.contains("pitch")
    }
    @Expect(pitchRejected)
}

private func isNoSource(source: ?Rect): Bool {
    match (source) {
        case None => true
        case Some(_) => false
    }
}

private func isNoCenter(center: ?Point): Bool {
    match (center) {
        case None => true
        case Some(_) => false
    }
}

private func isNoFlip(flip: TextureFlip): Bool {
    match (flip) {
        case TextureFlip.None => true
        case _ => false
    }
}

private func isHorizontalFlip(flip: TextureFlip): Bool {
    match (flip) {
        case TextureFlip.Horizontal => true
        case _ => false
    }
}

@Test
func streamingYuvSizeValidationRejectsOddAndNonPositiveDimensions(): Unit {
    var oddWidth = false
    try {
        validateStreamingYuvSize(3, 2)
    } catch (e: CuiException) {
        oddWidth = e.message.contains("even")
    }
    @Expect(oddWidth)

    var oddHeight = false
    try {
        validateStreamingYuvSize(4, 3)
    } catch (e: CuiException) {
        oddHeight = e.message.contains("even")
    }
    @Expect(oddHeight)

    var nonPositive = false
    try {
        validateStreamingYuvSize(0, 2)
    } catch (e: CuiException) {
        nonPositive = e.message.contains("positive")
    }
    @Expect(nonPositive)

    validateStreamingYuvSize(4, 2)
}

@Test
func streamingYuvPlanesValidationRejectsNullAndShortPitch(): Unit {
    let plane = unsafe { LibC.malloc<UInt8>() }
    try (resource = plane.asResource()) {
        var nullRejected = false
        try {
            validateStreamingYuvPlanes(
                CPointer<UInt8>(), 4, resource.value, 2, resource.value, 2, 4, 2)
        } catch (e: CuiException) {
            nullRejected = e.message.contains("null")
        }
        @Expect(nullRejected)

        var yPitchRejected = false
        try {
            validateStreamingYuvPlanes(
                resource.value, 3, resource.value, 2, resource.value, 2, 4, 2)
        } catch (e: CuiException) {
            yPitchRejected = e.message.contains("pitch")
        }
        @Expect(yPitchRejected)

        var uvPitchRejected = false
        try {
            validateStreamingYuvPlanes(
                resource.value, 4, resource.value, 1, resource.value, 2, 4, 2)
        } catch (e: CuiException) {
            uvPitchRejected = e.message.contains("pitch")
        }
        @Expect(uvPitchRejected)

        validateStreamingYuvPlanes(
            resource.value, 4, resource.value, 2, resource.value, 2, 4, 2)
    }
}

@Test
func streamingYuvArrayValidationRequiresFullBufferAndComputesPlaneSizes(): Unit {
    let (ySize, uvSize) = validateStreamingYuvArray(
        Array<UInt8>(12, {_ => UInt8(0)}), 4, 2)
    @Expect(ySize, Int64(8))
    @Expect(uvSize, Int64(2))

    var shortRejected = false
    try {
        let _ = validateStreamingYuvArray(Array<UInt8>(11, {_ => UInt8(0)}), 4, 2)
    } catch (e: CuiException) {
        shortRejected = e.message.contains("W*H*3/2")
    }
    @Expect(shortRejected)

    var oddRejected = false
    try {
        let _ = validateStreamingYuvArray(Array<UInt8>(64, {_ => UInt8(0)}), 3, 2)
    } catch (e: CuiException) {
        oddRejected = e.message.contains("even")
    }
    @Expect(oddRejected)
}

@When[os == "macOS"]
@Test
func yuvStreamingTextureRejectsCrossFormatUploadsAndShortArrays(): Unit {
    let window = SdlWindow(WindowSpec("YUV format guard test", 8, 8, supersample: 1))
    try {
        let rgba = window.renderer.createStreamingRgbaTexture(4, 2)
        let yuv = window.renderer.createStreamingYuv420pTexture(4, 2)
        try {
            var rgbaRejected = false
            try {
                rgba.updateYuv420p(Array<UInt8>(12, {_ => UInt8(0)}))
            } catch (e: CuiException) {
                rgbaRejected = e.message.contains("non-YUV420P")
            }
            @Expect(rgbaRejected)

            var yuvRejected = false
            try {
                yuv.updateRgba(Array<UInt8>(32, {_ => UInt8(0)}), 16)
            } catch (e: CuiException) {
                yuvRejected = e.message.contains("YUV420P")
            }
            @Expect(yuvRejected)

            var shortRejected = false
            try {
                yuv.updateYuv420p(Array<UInt8>(11, {_ => UInt8(0)}))
            } catch (e: CuiException) {
                shortRejected = e.message.contains("W*H*3/2")
            }
            @Expect(shortRejected)

            var oddRejected = false
            try {
                let _ = window.renderer.createStreamingYuv420pTexture(3, 2)
            } catch (e: CuiException) {
                oddRejected = e.message.contains("even")
            }
            @Expect(oddRejected)

            yuv.close()
            var closedRejected = false
            try {
                yuv.updateYuv420p(Array<UInt8>(12, {_ => UInt8(0)}))
            } catch (e: CuiException) {
                closedRejected = e.message.contains("closed")
            }
            @Expect(closedRejected)
        } finally {
            rgba.close()
            yuv.close()
        }
    } finally {
        window.close()
    }
}

@When[os == "macOS"]
@Test
func yuvStreamingTextureUploadsAndRendersNeutralGray(): Unit {
    let window = SdlWindow(WindowSpec("YUV upload test", 8, 8, supersample: 1))
    try {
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
                    @Expect(r >= 120 && r <= 136)
                    @Expect(g >= 120 && g <= 136)
                    @Expect(b >= 120 && b <= 136)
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

@Test
func yuvStreamingTextureHeadlessRendererIsRejected(): Unit {
    let renderer = Renderer.headless()
    var rejected = false
    try {
        let _ = renderer.createStreamingYuv420pTexture(4, 2)
    } catch (e: CuiException) {
        rejected = e.message.contains("headless")
    }
    @Expect(rejected)

    var oddFirst = false
    try {
        let _ = renderer.createStreamingYuv420pTexture(3, 2)
    } catch (e: CuiException) {
        oddFirst = e.message.contains("even")
    }
    @Expect(oddFirst)
}

@Test
func yuvStreamingSizeAcceptsMinimalEvenAndRejectsOneByTwo(): Unit {
    validateStreamingYuvSize(2, 2)
    validateStreamingYuvSize(16, 2)

    var oneByTwo = false
    try {
        validateStreamingYuvSize(1, 2)
    } catch (e: CuiException) {
        oneByTwo = e.message.contains("even")
    }
    @Expect(oneByTwo)

    var negative = false
    try {
        validateStreamingYuvSize(-2, 2)
    } catch (e: CuiException) {
        negative = e.message.contains("positive")
    }
    @Expect(negative)
}

@Test
func yuvStreamingArrayAcceptsOversizedBufferAndRejectsZeroSize(): Unit {
    let (ySize, uvSize) = validateStreamingYuvArray(
        Array<UInt8>(16, {_ => UInt8(0)}), 4, 2)
    @Expect(ySize, Int64(8))
    @Expect(uvSize, Int64(2))

    var zeroRejected = false
    try {
        let _ = validateStreamingYuvArray(Array<UInt8>(0, {_ => UInt8(0)}), 0, 0)
    } catch (e: CuiException) {
        zeroRejected = e.message.contains("positive")
    }
    @Expect(zeroRejected)
}

@When[os == "macOS"]
@Test
func yuvStreamingTextureRejectsNonStreamingAndNullPlanes(): Unit {
    let window = SdlWindow(WindowSpec("YUV guard test 2", 8, 8, supersample: 1))
    try {
        let target = window.renderer.createTargetTexture(4.0, 2.0)
        let yuv = window.renderer.createStreamingYuv420pTexture(4, 2)
        let plane = unsafe { LibC.malloc<UInt8>() }
        try (resource = plane.asResource()) {
            var nonStreaming = false
            try {
                target.updateYuv420p(Array<UInt8>(12, {_ => UInt8(0)}))
            } catch (e: CuiException) {
                nonStreaming = e.message.contains("streaming")
            }
            @Expect(nonStreaming)

            var nullPlane = false
            try {
                yuv.updateYuv420p(CPointer<UInt8>(), 4, resource.value, 2, resource.value, 2)
            } catch (e: CuiException) {
                nullPlane = e.message.contains("null")
            }
            @Expect(nullPlane)

            var shortPitch = false
            try {
                yuv.updateYuv420p(resource.value, 4, resource.value, 1, resource.value, 2)
            } catch (e: CuiException) {
                shortPitch = e.message.contains("pitch")
            }
            @Expect(shortPitch)
        } finally {
            target.close()
            yuv.close()
        }
    } finally {
        window.close()
    }
}

@When[os == "macOS"]
@Test
func yuvStreamingTextureStaysUsableAfterRejectedUploads(): Unit {
    let window = SdlWindow(WindowSpec("YUV recovery test", 8, 8, supersample: 1))
    try {
        let texture = window.renderer.createStreamingYuv420pTexture(4, 2)
        let target = window.renderer.createTargetTexture(4.0, 2.0)
        try {
            var shortRejected = false
            try {
                texture.updateYuv420p(Array<UInt8>(11, {_ => UInt8(0)}))
            } catch (e: CuiException) {
                shortRejected = e.message.contains("W*H*3/2")
            }
            @Expect(shortRejected)

            var rgbaRejected = false
            try {
                texture.updateRgba(Array<UInt8>(32, {_ => UInt8(0)}), 16)
            } catch (e: CuiException) {
                rgbaRejected = e.message.contains("YUV420P")
            }
            @Expect(rgbaRejected)

            texture.updateYuv420p(Array<UInt8>(12, {_ => UInt8(128)}))
            window.renderer.renderToTexture(target, 4.0, 2.0, Color.rgb(0, 0, 0)) {
                window.renderer.texture(texture, Rect(0.0, 0.0, 4.0, 2.0))
                try (surface = window.renderer.captureSurface()) {
                    var red: UInt8 = 0; var green: UInt8 = 0; var blue: UInt8 = 0; var alpha: UInt8 = 0
                    @Expect(unsafe { SDL_ReadSurfacePixel(surface.ptr, 1, 1,
                        inout red, inout green, inout blue, inout alpha) })
                    let r = Int64(red); let g = Int64(green); let b = Int64(blue)
                    @Expect(r >= 120 && r <= 136)
                    @Expect(g >= 120 && g <= 136)
                    @Expect(b >= 120 && b <= 136)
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

@When[os == "macOS"]
@Test
func yuvStreamingTextureKeepsPlaneOrderWhenUAndVDiffer(): Unit {
    let window = SdlWindow(WindowSpec("YUV plane order test", 8, 8, supersample: 1))
    try {
        let texture = window.renderer.createStreamingYuv420pTexture(4, 2)
        let target = window.renderer.createTargetTexture(4.0, 2.0)
        try {
            // Y=128, U=200, V=128 must render blue-dominant. If U and V were swapped the
            // result would be red-dominant instead.
            let yuv = Array<UInt8>(12, {i =>
                if (i < 8) { UInt8(128) } else if (i < 10) { UInt8(200) } else { UInt8(128) }
            })
            texture.updateYuv420p(yuv)
            window.renderer.renderToTexture(target, 4.0, 2.0, Color.rgb(0, 0, 0)) {
                window.renderer.texture(texture, Rect(0.0, 0.0, 4.0, 2.0))
                try (surface = window.renderer.captureSurface()) {
                    var red: UInt8 = 0; var green: UInt8 = 0; var blue: UInt8 = 0; var alpha: UInt8 = 0
                    @Expect(unsafe { SDL_ReadSurfacePixel(surface.ptr, 1, 1,
                        inout red, inout green, inout blue, inout alpha) })
                    let r = Int64(red); let g = Int64(green); let b = Int64(blue)
                    @Expect(b > r + 40)
                    @Expect(b > g + 40)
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

@When[os == "macOS"]
@Test
func yuvStreamingTextureAcceptsPaddedPlanePitches(): Unit {
    let window = SdlWindow(WindowSpec("YUV padded pitch test", 8, 8, supersample: 1))
    try {
        let texture = window.renderer.createStreamingYuv420pTexture(4, 2)
        let target = window.renderer.createTargetTexture(4.0, 2.0)
        try {
            let yArr = Array<UInt8>(16, {_ => UInt8(128)})
            let uArr = Array<UInt8>(8, {_ => UInt8(128)})
            let vArr = Array<UInt8>(8, {_ => UInt8(128)})
            unsafe {
                let yBorrowed = acquireArrayRawData(yArr)
                let uBorrowed = acquireArrayRawData(uArr)
                let vBorrowed = acquireArrayRawData(vArr)
                try {
                    // Padded pitches: Y pitch 8 for width 4, U/V pitch 4 for width/2 = 2.
                    texture.updateYuv420p(yBorrowed.pointer, 8, uBorrowed.pointer, 4, vBorrowed.pointer, 4)
                } finally {
                    releaseArrayRawData(yBorrowed)
                    releaseArrayRawData(uBorrowed)
                    releaseArrayRawData(vBorrowed)
                }
            }
            window.renderer.renderToTexture(target, 4.0, 2.0, Color.rgb(0, 0, 0)) {
                window.renderer.texture(texture, Rect(0.0, 0.0, 4.0, 2.0))
                try (surface = window.renderer.captureSurface()) {
                    var red: UInt8 = 0; var green: UInt8 = 0; var blue: UInt8 = 0; var alpha: UInt8 = 0
                    @Expect(unsafe { SDL_ReadSurfacePixel(surface.ptr, 1, 1,
                        inout red, inout green, inout blue, inout alpha) })
                    let r = Int64(red); let g = Int64(green); let b = Int64(blue)
                    @Expect(r >= 120 && r <= 136)
                    @Expect(g >= 120 && g <= 136)
                    @Expect(b >= 120 && b <= 136)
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

@When[os == "macOS"]
@Test
func yuvStreamingTextureMinimalTwoByTwoUploadsAndRenders(): Unit {
    let window = SdlWindow(WindowSpec("YUV minimal test", 8, 8, supersample: 1))
    try {
        let texture = window.renderer.createStreamingYuv420pTexture(2, 2)
        let target = window.renderer.createTargetTexture(2.0, 2.0)
        try {
            let yuv = Array<UInt8>(6, {_ => UInt8(128)})
            texture.updateYuv420p(yuv)
            window.renderer.renderToTexture(target, 2.0, 2.0, Color.rgb(0, 0, 0)) {
                window.renderer.texture(texture, Rect(0.0, 0.0, 2.0, 2.0))
                try (surface = window.renderer.captureSurface()) {
                    var red: UInt8 = 0; var green: UInt8 = 0; var blue: UInt8 = 0; var alpha: UInt8 = 0
                    @Expect(unsafe { SDL_ReadSurfacePixel(surface.ptr, 0, 0,
                        inout red, inout green, inout blue, inout alpha) })
                    let r = Int64(red); let g = Int64(green); let b = Int64(blue)
                    @Expect(r >= 120 && r <= 136)
                    @Expect(g >= 120 && g <= 136)
                    @Expect(b >= 120 && b <= 136)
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
