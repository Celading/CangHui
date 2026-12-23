package sdl

internal let SDL_PIXELFORMAT_RGBA32: UInt32 = UInt32(0x16762004)
internal let SDL_PIXELFORMAT_IYUV: UInt32 = UInt32(0x56555949)

foreign {
    func SDL_IOFromFile(file: CString, mode: CString): CPointer<Unit>
    func SDL_GetIOSize(stream: CPointer<Unit>): Int64
    func SDL_ReadIO(stream: CPointer<Unit>, pixels: CPointer<UInt8>, size: UIntNative): UIntNative
    func SDL_SeekIO(stream: CPointer<Unit>, offset: Int64, whence: Int32): Int64
    func SDL_CloseIO(stream: CPointer<Unit>): Bool
    func SDL_LoadPNG_IO(stream: CPointer<Unit>, closeio: Bool): CPointer<Unit>
    func SDL_LoadBMP_IO(stream: CPointer<Unit>, closeio: Bool): CPointer<Unit>
    func SDL_CreateSurface(width: Int32, height: Int32, format: UInt32): CPointer<Unit>

    func SDL_DestroySurface(surface: CPointer<Unit>): Unit

    func SDL_LoadBMP(file: CString): CPointer<Unit>

    func SDL_LoadPNG(file: CString): CPointer<Unit>

    func SDL_SaveBMP(surface: CPointer<Unit>, file: CString): Bool

    func SDL_SavePNG(surface: CPointer<Unit>, file: CString): Bool

    func SDL_WriteSurfacePixel(
        surface: CPointer<Unit>,
        x: Int32,
        y: Int32,
        r: UInt8,
        g: UInt8,
        b: UInt8,
        a: UInt8
    ): Bool

    func SDL_ClearSurface(surface: CPointer<Unit>, r: Float32, g: Float32, b: Float32, a: Float32): Bool

    func SDL_ScaleSurface(surface: CPointer<Unit>, width: Int32, height: Int32,
        scaleMode: Int32): CPointer<Unit>
}
