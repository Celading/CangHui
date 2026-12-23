package sdl

/*
 * Tightly packed RGBA readback from an SDL surface.
 *
 * SDL_RenderReadPixels returns a surface in whatever format the active renderer
 * produced. Measured on the software renderer (SDL_VIDEODRIVER=dummy) that is
 * SDL_PIXELFORMAT_XRGB8888, whose bytes are B,G,R,X on a little-endian host. A
 * recorder that pipes raw frames to an encoder needs real R,G,B,A order, so the
 * surface is converted to SDL_PIXELFORMAT_RGBA32 (ABGR8888 on little-endian)
 * whenever its stored format differs, and rows are copied without the pitch
 * padding.
 */

internal let SDL_SURFACE_LOCK_NEEDED: UInt32 = UInt32(0x00000002)

@C
internal struct SdlSurfaceHeader {
    var flags: UInt32 = 0
    var format: UInt32 = 0
    var w: Int32 = 0
    var h: Int32 = 0
    var pitch: Int32 = 0
    var pixels: CPointer<UInt8> = CPointer<UInt8>()
    var refcount: Int32 = 0
    var reserved: CPointer<Unit> = CPointer<Unit>()
}

foreign {
    func SDL_LockSurface(surface: CPointer<Unit>): Bool

    func SDL_UnlockSurface(surface: CPointer<Unit>): Unit

    func SDL_ConvertSurface(surface: CPointer<Unit>, format: UInt32): CPointer<Unit>

    func memcpy(dst: CPointer<Unit>, src: CPointer<Unit>, count: UIntNative): CPointer<Unit>
}

internal func surfaceHeader(surface: CPointer<Unit>): SdlSurfaceHeader {
    unsafe { CPointer<SdlSurfaceHeader>(surface).read() }
}

/**
 * Copies one surface as tightly packed RGBA32 bytes, top row first, four bytes per
 * pixel. Returns an empty array for a surface with no drawable area.
 */
internal func surfaceRgbaBytes(surface: CPointer<Unit>): Array<UInt8> {
    var header = surfaceHeader(surface)
    if (header.w <= 0 || header.h <= 0) { return Array<UInt8>() }
    var converted = CPointer<Unit>()
    var source = surface
    if (header.format != SDL_PIXELFORMAT_RGBA32) {
        converted = unsafe { SDL_ConvertSurface(surface, SDL_PIXELFORMAT_RGBA32) }
        if (converted.isNull()) {
            throw CuiException("SDL_ConvertSurface to RGBA32 failed: ${lastSdlError()}")
        }
        source = converted
        header = surfaceHeader(source)
    }
    try {
        let rowBytes = Int64(header.w) * 4
        if (Int64(header.pitch) < rowBytes) {
            throw CuiException("surface pitch ${header.pitch} is smaller than one row (${rowBytes} bytes)")
        }
        let total = rowBytes * Int64(header.h)
        let out = Array<UInt8>(total, repeat: 0)
        let locked = (header.flags & SDL_SURFACE_LOCK_NEEDED) != UInt32(0)
        if (locked && !unsafe { SDL_LockSurface(source) }) {
            throw CuiException("SDL_LockSurface failed: ${lastSdlError()}")
        }
        try {
            unsafe {
                var borrowed = acquireArrayRawData(out)
                try {
                    let destination = borrowed.pointer
                    for (y in 0..header.h) {
                        let rowSource = header.pixels + Int64(y) * Int64(header.pitch)
                        let rowDestination = destination + Int64(y) * rowBytes
                        let _ = memcpy(CPointer<Unit>(rowDestination), CPointer<Unit>(rowSource),
                            UIntNative(rowBytes))
                    }
                } finally { releaseArrayRawData(borrowed) }
            }
        } finally {
            if (locked) { unsafe { SDL_UnlockSurface(source) } }
        }
        out
    } finally {
        if (converted.isNotNull()) { unsafe { SDL_DestroySurface(converted) } }
    }
}
